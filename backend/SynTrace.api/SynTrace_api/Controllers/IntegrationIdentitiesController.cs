using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;
using SynTrace.Application.Contracts;
using SynTrace.Application.Contracts.Repositories;

namespace SynTrace.Api.Controllers;

[ApiController]
[Authorize]
[ResponseCache(NoStore = true, Location = ResponseCacheLocation.None)]
[Route("api/integrations/identities")]
public sealed class IntegrationIdentitiesController(
    IEmployeeIdentityLookupRepository identities, ICurrentTenant tenant, ICurrentEmployee currentEmployee) : ControllerBase
{
    [HttpGet("me")]
    public async Task<IActionResult> GetMyLinks(CancellationToken ct)
    {
        var identity = await identities.GetEmployeeIdentityAsync(tenant.CompanyId, currentEmployee.EmployeeId, ct);
        if (identity is null)
            return Forbid();

        var github = identity.GitHubUserId is { } userId
            ? new { userId, login = identity.GitHubLogin } : null;
        var jira = identity.JiraAccountId is { } accountId
            ? new { accountId, cloudId = identity.JiraCloudId } : null;

        return Ok(new
        {
            employeeId = identity.EmployeeId,
            github,
            jira,
            linkedTogether = github is not null && jira is not null,
            jiraIdentityAmbiguous = identity.JiraIdentityAmbiguous
        });
    }
}
