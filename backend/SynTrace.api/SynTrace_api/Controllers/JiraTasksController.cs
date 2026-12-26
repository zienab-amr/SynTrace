using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;
using SynTrace.Api.Authorization;
using SynTrace.Application.Contracts.Authorization;
using SynTrace.Application.DTOs.Requests;
using SynTrace.Infrastructure.Integrations.Jira;

namespace SynTrace.Api.Controllers;

[ApiController]
[Authorize]
[ResponseCache(NoStore = true, Location = ResponseCacheLocation.None)]
public sealed class JiraTasksController(JiraTasksReadService tasks) : ControllerBase
{
    [HasPermission(PermissionKeys.Tasks.Read)]
    [HttpGet("api/tasks")]
    public async Task<IActionResult> List([FromQuery] JiraTasksQuery filter, CancellationToken ct)
        => Ok(await tasks.ListAsync(filter, null, false, false, ct));

    [HasPermission(PermissionKeys.Tasks.ReadOwn)]
    [HttpGet("api/tasks/me")]
    public async Task<IActionResult> Mine([FromQuery] JiraTasksQuery filter, CancellationToken ct)
        => Ok(await tasks.ListAsync(filter, null, true, false, ct));

    // The service authorizes Tasks.Read OR Tasks.ReadOwn (the latter only for own issues).
    [HasPermission(PermissionKeys.Jira.Read)]
    [HttpGet("api/tasks/{issueKey}")]
    public async Task<IActionResult> Detail(string issueKey, CancellationToken ct)
        => Ok(await tasks.DetailAsync(issueKey, ct));

    [HasPermission(PermissionKeys.Tasks.Read)]
    [HttpGet("api/bugs")]
    public async Task<IActionResult> Bugs([FromQuery] JiraTasksQuery filter, CancellationToken ct)
        => Ok(await tasks.ListAsync(filter, null, false, true, ct));

    [HasPermission(PermissionKeys.Tasks.Read)]
    [HttpGet("api/projects/{projectId}/jira/issues")]
    public async Task<IActionResult> ProjectIssues(string projectId, [FromQuery] JiraTasksQuery filter, CancellationToken ct)
        => Ok(await tasks.ListAsync(filter, projectId, false, false, ct));

    [HasPermission(PermissionKeys.Tasks.Read)]
    [HttpGet("api/projects/{projectId}/jira/bugs")]
    public async Task<IActionResult> ProjectBugs(string projectId, [FromQuery] JiraTasksQuery filter, CancellationToken ct)
        => Ok(await tasks.ListAsync(filter, projectId, false, true, ct));
}
