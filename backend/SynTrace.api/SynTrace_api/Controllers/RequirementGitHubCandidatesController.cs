using System.ComponentModel.DataAnnotations;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;
using SynTrace.Api.Authorization;
using SynTrace.Application.Contracts.Authorization;
using SynTrace.Application.DTOs.Responses;
using SynTrace.Infrastructure.Services.Knowledge;

namespace SynTrace.Api.Controllers;

[ApiController]
[Authorize]
[HasPermission(PermissionKeys.KnowledgeGraph.Read)]
[ResponseCache(NoStore = true, Location = ResponseCacheLocation.None)]
[Route("api/traceability/requirements/{requirementId:guid}/github-candidates")]
public sealed class RequirementGitHubCandidatesController(RequirementTraceabilityReadService traceability)
    : ControllerBase
{
    [HttpGet]
    public Task<RequirementGitHubCandidatesPageDTO> List(Guid requirementId,
        [FromQuery, Required, StringLength(450)] string projectId,
        [FromQuery] string kind = "pull_request",
        [FromQuery, Range(0, int.MaxValue - 100)] int offset = 0,
        [FromQuery, Range(1, 100)] int limit = 30, CancellationToken ct = default)
        => traceability.ListGitHubCandidatesAsync(projectId, requirementId, kind, offset, limit, ct);
}
