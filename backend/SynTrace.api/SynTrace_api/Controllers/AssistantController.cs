using System.ComponentModel.DataAnnotations;
using MediatR;
using System.Text.Json;
using Microsoft.AspNetCore.Http.Features;
using Microsoft.Extensions.Options;
using SynTrace.Application.Exceptions;
using SynTrace.Api.Errors;
using SynTrace.Infrastructure.Options;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;
using Microsoft.AspNetCore.RateLimiting;
using Microsoft.AspNetCore.SignalR;
using SynTrace.Api.Realtime;
using SynTrace.Infrastructure.Identity;
using SynTrace.Infrastructure.Persistence.Context;
using SynTrace.Application.Contracts;
using SynTrace.Application.DTOs.Responses;
using SynTrace.Infrastructure.Services.Assistant;
using SynTrace.Infrastructure.Services.Authorization;
using SynTrace.Api.Authorization;
using SynTrace.Application.Contracts.Authorization;
using SynTrace.Application.Features.Assistant.Commands.AskAssistant;
using SynTrace.Application.Features.Assistant.Commands.DeleteConversation;
using SynTrace.Application.Features.Assistant.Commands.RenameConversation;
using SynTrace.Application.Features.Assistant.Commands.SetConversationPinned;
using SynTrace.Application.Features.Assistant.Queries.GetConversationMessages;
using SynTrace.Application.Features.Assistant.Queries.GetConversations;

namespace SynTrace.Api.Controllers;

[ApiController]
[Authorize]
[Route("api/assistant")]
[ResponseCache(NoStore = true, Location = ResponseCacheLocation.None)]
public sealed class AssistantController(IMediator mediator) : ControllerBase
{
    public const string RateLimitPolicy = "assistant";

    [HasPermission(PermissionKeys.Assistant.Use)]
    [HttpPost("ask")]
    [EnableRateLimiting(RateLimitPolicy)]
    public async Task<IActionResult> Ask([FromBody] AskAssistantCommand request, CancellationToken ct)
    {
        var result = await mediator.Send(request, ct);
        return result.Status == "working" ? Accepted(result) : Ok(result);
    }

    [HasPermission(PermissionKeys.Assistant.Use)]
    [HttpPost("ask/stream")]
    [EnableRateLimiting(RateLimitPolicy)]
    public async Task<IActionResult> AskStream([FromBody] AskAssistantCommand request,
        [FromServices] IOptions<AiServiceOptions> options,
        [FromServices] ILogger<AssistantController> logger, CancellationToken ct)
    {
        // React can fall back to JSON only before we accept the turn. Keep real outages as 503.
        if (!options.Value.EnableAssistantStreaming)
            return Problem(statusCode: StatusCodes.Status501NotImplemented, title: "Assistant streaming is disabled.");
        if (!Guid.TryParse(request.ClientMessageId, out _))
            return Problem(statusCode: 400, title: "clientMessageId must be a UUID.");

        var json = new JsonSerializerOptions(JsonSerializerDefaults.Web);
        async Task SendAsync(string name, object value, CancellationToken token)
        {
            token.ThrowIfCancellationRequested();
            if (!Response.HasStarted)
            {
                Response.ContentType = "text/event-stream";
                Response.Headers["Cache-Control"] = "no-store, no-transform";
                Response.Headers["X-Accel-Buffering"] = "no";
                HttpContext.Features.Get<IHttpResponseBodyFeature>()?.DisableBuffering();
            }
            await Response.WriteAsync($"event: {name}\ndata: {JsonSerializer.Serialize(value, json)}\n\n", token);
            await Response.Body.FlushAsync(token);
        }

        try
        {
            var result = await mediator.Send(request with { Stream = SendAsync }, ct);
            if (result.Status == "cancelled")
                await SendAsync("cancelled", result, ct);
            else
            {
                // Final citations are enriched and authorization-checked by the
                // same persisted lifecycle used by the existing JSON endpoint.
                await SendAsync("completed", result, ct);
            }
        }
        catch (OperationCanceledException) when (ct.IsCancellationRequested) { }
        catch (OperationCanceledException) when (Response.HasStarted)
        {
            await SendAsync("cancelled", new { status = "cancelled" }, ct);
        }
        catch (RequestFailureException ex) when (Response.HasStarted)
        {
            await SendAsync("error", new
            {
                status = ex.StatusCode, code = ApiProblems.Code(ex.StatusCode),
                message = ex.Message, traceId = HttpContext.TraceIdentifier
            }, ct);
        }
        catch (Exception ex) when (Response.HasStarted)
        {
            logger.LogWarning("Assistant stream failed ({ErrorType}).", ex.GetType().Name);
            if (!ct.IsCancellationRequested)
                await SendAsync("error", new
                {
                    status = 500, code = ApiProblems.Code(500),
                    message = "Assistant stream failed.", traceId = HttpContext.TraceIdentifier
                }, ct);
        }
        return new EmptyResult();
    }

    // The client UUID is available before the first ask response, even in a new chat.
    [HasPermission(PermissionKeys.Assistant.Use)]
    [HttpPost("requests/{clientMessageId}/cancel")]
    public async Task<IActionResult> CancelByClientMessageId(string clientMessageId,
        [FromServices] AssistantCancellationService cancellation,
        [FromServices] IHubContext<ProjectStatusHub> hub,
        [FromServices] ProjectStatusSubscriptions subscriptions, [FromServices] SynTraceDbContext db,
        [FromServices] ICurrentTenant tenant, [FromServices] ICurrentEmployee employee,
        [FromServices] EmployeePermissionReader permissions, [FromServices] ILogger<AssistantController> logger,
        CancellationToken ct)
    {
        var result = await cancellation.CancelAsync(clientMessageId, null, true, ct);
        await NotifyCancellationAsync(result, hub, subscriptions, db, tenant.CompanyId, employee.EmployeeId, permissions, logger);
        return Ok(result);
    }

    [HasPermission(PermissionKeys.Assistant.Use)]
    [HttpPost("conversations/{conversationId}/messages/{messageId}/cancel")]
    public async Task<IActionResult> CancelMessage(string conversationId, string messageId,
        [FromServices] AssistantCancellationService cancellation,
        [FromServices] IHubContext<ProjectStatusHub> hub,
        [FromServices] ProjectStatusSubscriptions subscriptions, [FromServices] SynTraceDbContext db,
        [FromServices] ICurrentTenant tenant, [FromServices] ICurrentEmployee employee,
        [FromServices] EmployeePermissionReader permissions, [FromServices] ILogger<AssistantController> logger,
        CancellationToken ct)
    {
        var result = await cancellation.CancelAsync(messageId, conversationId, false, ct);
        await NotifyCancellationAsync(result, hub, subscriptions, db, tenant.CompanyId, employee.EmployeeId, permissions, logger);
        return Ok(result);
    }

    private static async Task NotifyCancellationAsync(AssistantCancellationResponseDTO result,
        IHubContext<ProjectStatusHub> hub, ProjectStatusSubscriptions subscriptions,
        SynTraceDbContext db, string companyId, string employeeId,
        EmployeePermissionReader permissions, ILogger<AssistantController> logger)
    {
        // SQL has committed already. SignalR is an optional history-refresh hint,
        // not a reason to report failure for a successful cancellation.
        using var timeout = new CancellationTokenSource(TimeSpan.FromSeconds(3));
        try
        {
            foreach (var connection in subscriptions.Connections(companyId, employeeId))
            {
                if (!await JwtSessionValidator.IsActiveAsync(db, connection.Identity, timeout.Token))
                {
                    subscriptions.RemoveConnection(connection.Connection);
                    continue;
                }
                if (!await permissions.CanReadAssistantHistoryAsync(companyId, employeeId, timeout.Token)) return;
                if (!subscriptions.IsConnected(connection.Connection, connection.Identity)) continue;
                await hub.Clients.Client(connection.Connection).SendAsync("assistantAnswerReady", new
                {
                    conversationId = result.ConversationId, messageId = result.MessageId,
                    clientMessageId = result.ClientMessageId, status = result.Status
                }, timeout.Token);
            }
        }
        catch (Exception ex)
        {
            logger.LogWarning("Assistant cancellation notification failed ({ErrorType}).", ex.GetType().Name);
        }
    }

    [HasPermission(PermissionKeys.Assistant.ReadHistory)]
    [HttpGet("conversations")]
    public async Task<IActionResult> GetConversations(CancellationToken ct)
        => Ok(await mediator.Send(new GetConversationsQuery(), ct));

    [HasPermission(PermissionKeys.Assistant.ReadHistory)]
    [HttpGet("conversations/{id}/messages")]
    public async Task<IActionResult> GetMessages(string id, CancellationToken ct)
        => Ok(await mediator.Send(new GetConversationMessagesQuery(id), ct));

    public sealed record RenameConversationRequest([Required] string Title);

    [HasPermission(PermissionKeys.Assistant.ReadHistory)]
    [HttpPut("conversations/{id}/title")]
    public async Task<IActionResult> RenameConversation(string id,
        [FromBody] RenameConversationRequest request, CancellationToken ct)
    {
        await mediator.Send(new RenameConversationCommand(id, request.Title), ct);
        return NoContent();
    }

    public sealed record SetConversationPinnedRequest([Required] bool? IsPinned);

    [HasPermission(PermissionKeys.Assistant.ReadHistory)]
    [HttpPut("conversations/{id}/pin")]
    public async Task<IActionResult> SetConversationPinned(string id,
        [FromBody] SetConversationPinnedRequest request, CancellationToken ct)
    {
        if (request.IsPinned is not bool isPinned)
            return BadRequest(new { message = "isPinned is required." });
        await mediator.Send(new SetConversationPinnedCommand(id, isPinned), ct);
        return NoContent();
    }

    [HasPermission(PermissionKeys.Assistant.DeleteHistory)]
    [HttpDelete("conversations/{id}")]
    public async Task<IActionResult> DeleteConversation(string id, CancellationToken ct)
    {
        await mediator.Send(new DeleteConversationCommand(id), ct);
        return NoContent();
    }
}
