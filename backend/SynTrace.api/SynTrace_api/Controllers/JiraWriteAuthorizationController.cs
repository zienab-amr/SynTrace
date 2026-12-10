using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;
using SynTrace.Application.Contracts;
using SynTrace.Application.DTOs.Requests;
using SynTrace.Application.Exceptions;
using SynTrace.Infrastructure.Integrations.Jira;

namespace SynTrace.Api.Controllers;

// Preflight only. No tokens, connection identifiers or Jira mutation endpoints
// are exposed to the browser. Never reuse its result as execution authorization.
[ApiController]
[Authorize]
[ResponseCache(NoStore = true, Location = ResponseCacheLocation.None)]
[Route("api/integrations/jira/write")]
public sealed class JiraWriteAuthorizationController(JiraWriteAuthorizationService authorization,
    ICurrentTenant tenant, ICurrentEmployee employee) : ControllerBase
{
    // Explicit write-mode entry point. Normal read-only /assistant/ask is unchanged.
    [HttpPost("preview")]
    [RequestSizeLimit(65536)]
    public async Task<IActionResult> Preview(JiraPreviewRequest request,
        [FromServices] JiraPreviewStore store, CancellationToken ct)
    {
        try { return Ok(await store.CreateAsync(tenant.CompanyId, employee.EmployeeId, request, ct)); }
        catch (RequestFailureException ex) { return Problem(statusCode: ex.StatusCode, detail: ex.Message); }
        catch (Microsoft.Data.SqlClient.SqlException ex) when (ex.Number is 1205 or 1222)
        { return Conflict(new { code = "jira_authorization_busy" }); }
    }

    [HttpGet("preview/{previewId:guid}")]
    public Task<IActionResult> GetPreview(Guid previewId, [FromServices] JiraPreviewStore store, CancellationToken ct) =>
        PreviewResult(() => store.ReadAsync(tenant.CompanyId, employee.EmployeeId, previewId, ct));

    [HttpPost("preview/{previewId:guid}/revise")]
    [RequestSizeLimit(16384)]
    public Task<IActionResult> RevisePreview(Guid previewId, JiraPreviewRevisionRequest request,
        [FromServices] JiraPreviewStore store, CancellationToken ct) =>
        PreviewResult(() => store.ReviseAsync(tenant.CompanyId, employee.EmployeeId, previewId, request, ct));

    [HttpPost("preview/{previewId:guid}/metadata")]
    [RequestSizeLimit(16384)]
    public Task<IActionResult> ResolveMetadata(Guid previewId, JiraPreviewMetadataRequest request,
        [FromServices] JiraPreviewStore store, CancellationToken ct) =>
        PreviewResult(() => store.ResolveMetadataAsync(tenant.CompanyId, employee.EmployeeId, previewId, request, ct));

    [HttpPost("preview/{previewId:guid}/confirm")]
    [RequestSizeLimit(32768)]
    public Task<IActionResult> ConfirmPreview(Guid previewId, JiraPreviewConfirmationRequest request,
        [FromServices] JiraPreviewStore store, CancellationToken ct) =>
        PreviewResult(() => store.ConfirmAsync(tenant.CompanyId, employee.EmployeeId, previewId, request, ct));

    [HttpPost("preview/{previewId:guid}/execution/prepare")]
    [RequestSizeLimit(4096)]
    public Task<IActionResult> PrepareExecution(Guid previewId, JiraExecutionPrepareRequest request,
        [FromServices] JiraPreviewStore store, CancellationToken ct) =>
        PreviewResult(() => store.PrepareExecutionAsync(tenant.CompanyId, employee.EmployeeId, previewId, request, ct));

    [HttpPost("preview/{previewId:guid}/execution/stage")]
    [RequestSizeLimit(4096)]
    public Task<IActionResult> StageExecution(Guid previewId, JiraExecutionPrepareRequest request,
        [FromServices] JiraPreviewStore store, CancellationToken ct) =>
        PreviewResult(() => store.StageExecutionAsync(tenant.CompanyId, employee.EmployeeId, previewId, request, ct));

    [HttpGet("preview/{previewId:guid}/execution")]
    public Task<IActionResult> GetExecution(Guid previewId,
        [FromServices] JiraPreviewStore store, CancellationToken ct) =>
        PreviewResult(() => store.ReadExecutionAsync(tenant.CompanyId, employee.EmployeeId, previewId, ct));

    [HttpPost("preview/{previewId:guid}/execution/steps/{stepIndex:int}/execute")]
    [RequestSizeLimit(4096)]
    public Task<IActionResult> ExecuteStep(Guid previewId, int stepIndex, JiraExecutionStepRequest request,
        [FromServices] JiraPreviewStore store, CancellationToken ct) =>
        PreviewResult(() => store.ExecuteStepAsync(tenant.CompanyId, employee.EmployeeId, previewId, stepIndex, request, ct));

    [HttpPost("preview/{previewId:guid}/execution/steps/{stepIndex:int}/recover")]
    [RequestSizeLimit(4096)]
    public Task<IActionResult> RecoverExecution(Guid previewId, int stepIndex, JiraExecutionRecoveryRequest request,
        [FromServices] JiraPreviewStore store, CancellationToken ct) =>
        PreviewResult(() => store.RecoverExecutionAsync(tenant.CompanyId, employee.EmployeeId, previewId, stepIndex, request, ct));

    [HttpPost("preview/{previewId:guid}/discard")]
    [RequestSizeLimit(4096)]
    public async Task<IActionResult> DiscardPreview(Guid previewId, DiscardJiraPreviewRequest request,
        [FromServices] JiraPreviewStore store, CancellationToken ct)
    {
        try
        {
            await store.DiscardAsync(tenant.CompanyId, employee.EmployeeId, previewId, request.ExpectedRevision, ct);
            return NoContent();
        }
        catch (RequestFailureException ex) { return Problem(statusCode: ex.StatusCode, detail: ex.Message); }
        catch (Microsoft.Data.SqlClient.SqlException ex) when (ex.Number is 1205 or 1222)
        { return Conflict(new { code = "jira_preview_busy" }); }
    }

    private async Task<IActionResult> PreviewResult(Func<Task<object>> read)
    {
        try { return Ok(await read()); }
        catch (RequestFailureException ex) { return Problem(statusCode: ex.StatusCode, detail: ex.Message); }
        catch (Microsoft.Data.SqlClient.SqlException ex) when (ex.Number is 1205 or 1222)
        { return Conflict(new { code = "jira_preview_busy" }); }
    }

    [HttpPost("check")]
    [RequestSizeLimit(16384)]
    public async Task<IActionResult> Check(JiraWriteAuthorizationRequest request, CancellationToken ct)
    {
        try
        {
            var scope = await authorization.AuthorizeAsync(tenant.CompanyId, employee.EmployeeId, request, ct);
            return Ok(new { authorized = true, scope.ProjectId, scope.ProjectKey,
                actions = scope.Targets.Select(t => new { t.Operation, t.IssueKey }),
                confirmationRequired = true, executionEnabled = false });
        }
        catch (RequestFailureException ex) { return Problem(statusCode: ex.StatusCode, detail: ex.Message); }
        catch (Microsoft.Data.SqlClient.SqlException ex) when (ex.Number is 1205 or 1222)
        { return Conflict(new { code = "jira_authorization_busy" }); }
    }
}
