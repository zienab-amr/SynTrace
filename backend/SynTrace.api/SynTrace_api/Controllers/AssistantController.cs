using System.ComponentModel.DataAnnotations;
using MediatR;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;
using Microsoft.AspNetCore.RateLimiting;
using Microsoft.AspNetCore.SignalR;
using SynTrace.Api.Realtime;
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

    // The client UUID is available before the first ask response, even in a new chat.
    [HasPermission(PermissionKeys.Assistant.Use)]
    [HttpPost("requests/{clientMessageId}/cancel")]
    public async Task<IActionResult> CancelByClientMessageId(string clientMessageId,
        [FromServices] AssistantCancellationService cancellation,
        [FromServices] IHubContext<ProjectStatusHub> hub,
        [FromServices] ICurrentTenant tenant, [FromServices] ICurrentEmployee employee,
        [FromServices] EmployeePermissionReader permissions, [FromServices] ILogger<AssistantController> logger,
        CancellationToken ct)
    {
        var result = await cancellation.CancelAsync(clientMessageId, null, true, ct);
        await NotifyCancellationAsync(result, hub, tenant.CompanyId, employee.EmployeeId, permissions, logger);
        return Ok(result);
    }

    [HasPermission(PermissionKeys.Assistant.Use)]
    [HttpPost("conversations/{conversationId}/messages/{messageId}/cancel")]
    public async Task<IActionResult> CancelMessage(string conversationId, string messageId,
        [FromServices] AssistantCancellationService cancellation,
        [FromServices] IHubContext<ProjectStatusHub> hub,
        [FromServices] ICurrentTenant tenant, [FromServices] ICurrentEmployee employee,
        [FromServices] EmployeePermissionReader permissions, [FromServices] ILogger<AssistantController> logger,
        CancellationToken ct)
    {
        var result = await cancellation.CancelAsync(messageId, conversationId, false, ct);
        await NotifyCancellationAsync(result, hub, tenant.CompanyId, employee.EmployeeId, permissions, logger);
        return Ok(result);
    }

    private static async Task NotifyCancellationAsync(AssistantCancellationResponseDTO result,
        IHubContext<ProjectStatusHub> hub, string companyId, string employeeId,
        EmployeePermissionReader permissions, ILogger<AssistantController> logger)
    {
        // SQL has committed already. SignalR is an optional history-refresh hint,
        // not a reason to report failure for a successful cancellation.
        using var timeout = new CancellationTokenSource(TimeSpan.FromSeconds(3));
        try
        {
            if (await permissions.CanReadAssistantHistoryAsync(companyId, employeeId, timeout.Token))
                await hub.Clients.Group(ProjectStatusHub.AssistantGroup(companyId, employeeId))
                    .SendAsync("assistantAnswerReady", new
                    {
                        conversationId = result.ConversationId, messageId = result.MessageId,
                        clientMessageId = result.ClientMessageId, status = result.Status
                    }, timeout.Token);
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
