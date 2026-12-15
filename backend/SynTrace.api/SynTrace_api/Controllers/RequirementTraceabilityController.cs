using System.ComponentModel.DataAnnotations;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;
using SynTrace.Api.Authorization;
using SynTrace.Application.Contracts.Authorization;
using SynTrace.Application.DTOs.Requests;
using SynTrace.Application.DTOs.Responses;
using SynTrace.Infrastructure.Services.Knowledge;

namespace SynTrace.Api.Controllers;

[ApiController]
[Authorize]
[HasPermission(PermissionKeys.KnowledgeGraph.Read)]
[ResponseCache(NoStore = true, Location = ResponseCacheLocation.None)]
[Route("api/traceability/requirements")]
public sealed class RequirementTraceabilityController(RequirementTraceabilityReadService traceability)
    : ControllerBase
{
    [HttpGet]
    public Task<TraceableRequirementPageDTO> List([FromQuery] RequirementTraceabilityQuery query,
        CancellationToken ct) => traceability.ListAsync(query, ct);

    [HttpGet("matrix")]
    public Task<RequirementMatrixPageDTO> Matrix([FromQuery] RequirementTraceabilityQuery query,
        CancellationToken ct) => traceability.ReadMatrixAsync(query, ct);

    [HttpGet("{requirementId:guid}")]
    public Task<TraceableRequirementDTO> Detail(Guid requirementId,
        [FromQuery, Required, StringLength(450)] string projectId, CancellationToken ct)
        => traceability.DetailAsync(projectId, requirementId, ct);

    [HttpGet("{requirementId:guid}/history")]
    public Task<TraceableRequirementPageDTO> History(Guid requirementId,
        [FromQuery, Required, StringLength(450)] string projectId,
        [FromQuery, Range(0, int.MaxValue - 100)] int offset = 0,
        [FromQuery, Range(1, 100)] int limit = 30, CancellationToken ct = default)
        => traceability.HistoryAsync(projectId, requirementId, offset, limit, ct);

    [HttpGet("{requirementId:guid}/jira-links")]
    public Task<RequirementJiraLinksPageDTO> JiraLinks(Guid requirementId,
        [FromQuery, Required, StringLength(450)] string projectId,
        [FromQuery, Range(0, int.MaxValue - 100)] int offset = 0,
        [FromQuery, Range(1, 100)] int limit = 30, CancellationToken ct = default)
        => traceability.ListJiraLinksAsync(projectId, requirementId, offset, limit, ct);

    [HttpPost("{requirementId:guid}/jira-links")]
    public Task<RequirementJiraLinkDTO> LinkJira(Guid requirementId,
        [FromQuery, Required, StringLength(450)] string projectId,
        [FromBody] LinkRequirementJiraRequest request, CancellationToken ct)
        => traceability.LinkJiraAsync(projectId, requirementId, request, ct);

    [HttpDelete("{requirementId:guid}/jira-links/{linkId}")]
    public async Task<IActionResult> UnlinkJira(Guid requirementId, string linkId,
        [FromQuery, Required, StringLength(450)] string projectId,
        [FromQuery] Guid expectedEvidenceId, CancellationToken ct)
    {
        await traceability.UnlinkJiraAsync(projectId, requirementId, linkId, expectedEvidenceId, ct);
        return NoContent();
    }

    [HttpGet("{requirementId:guid}/jira-hierarchy")]
    public Task<RequirementJiraHierarchyDTO> JiraHierarchy(Guid requirementId,
        [FromQuery, Required, StringLength(450)] string projectId,
        [FromQuery, Range(1, 5)] int depth = 3,
        [FromQuery, Range(1, 200)] int limit = 100, CancellationToken ct = default)
        => traceability.ReadJiraHierarchyAsync(projectId, requirementId, depth, limit, ct);

    [HttpGet("{requirementId:guid}/github-links")]
    public Task<RequirementGitHubLinksPageDTO> GitHubLinks(Guid requirementId,
        [FromQuery, Required, StringLength(450)] string projectId,
        [FromQuery, Range(0, int.MaxValue - 100)] int offset = 0,
        [FromQuery, Range(1, 100)] int limit = 30, CancellationToken ct = default)
        => traceability.ListGitHubLinksAsync(projectId, requirementId, offset, limit, ct);

    [HttpPost("{requirementId:guid}/github-links")]
    public Task<RequirementGitHubLinkDTO> LinkGitHub(Guid requirementId,
        [FromQuery, Required, StringLength(450)] string projectId,
        [FromBody] LinkRequirementGitHubRequest request, CancellationToken ct)
        => traceability.LinkGitHubAsync(projectId, requirementId, request, ct);

    [HttpDelete("{requirementId:guid}/github-links/{linkId}")]
    public async Task<IActionResult> UnlinkGitHub(Guid requirementId, string linkId,
        [FromQuery, Required, StringLength(450)] string projectId,
        [FromQuery] Guid expectedEvidenceId, CancellationToken ct)
    {
        await traceability.UnlinkGitHubAsync(projectId, requirementId, linkId, expectedEvidenceId, ct);
        return NoContent();
    }

    [HttpGet("{requirementId:guid}/test-cases")]
    public Task<RequirementTestCasesPageDTO> TestCases(Guid requirementId,
        [FromQuery, Required, StringLength(450)] string projectId,
        [FromQuery, Range(0, int.MaxValue - 100)] int offset = 0,
        [FromQuery, Range(1, 100)] int limit = 30, CancellationToken ct = default)
        => traceability.ListTestCasesAsync(projectId, requirementId, offset, limit, ct);

    [HttpPost("{requirementId:guid}/test-cases")]
    public Task<RequirementTestCaseDTO> CreateTestCase(Guid requirementId,
        [FromQuery, Required, StringLength(450)] string projectId,
        [FromBody] CreateRequirementTestCaseRequest request, CancellationToken ct)
        => traceability.CreateTestCaseAsync(projectId, requirementId, request, ct);

    [HttpGet("{requirementId:guid}/test-cases/{testCaseId:guid}/executions")]
    public Task<RequirementTestExecutionsPageDTO> TestExecutions(Guid requirementId, Guid testCaseId,
        [FromQuery, Required, StringLength(450)] string projectId,
        [FromQuery, Range(0, int.MaxValue - 100)] int offset = 0,
        [FromQuery, Range(1, 100)] int limit = 30, CancellationToken ct = default)
        => traceability.ListTestExecutionsAsync(projectId, requirementId, testCaseId, offset, limit, ct);

    [HttpPost("{requirementId:guid}/test-cases/{testCaseId:guid}/executions")]
    public Task<RequirementTestExecutionDTO> RecordTestExecution(Guid requirementId, Guid testCaseId,
        [FromQuery, Required, StringLength(450)] string projectId,
        [FromBody] RecordRequirementTestExecutionRequest request, CancellationToken ct)
        => traceability.RecordTestExecutionAsync(projectId, requirementId, testCaseId, request, ct);

    [HttpGet("{requirementId:guid}/defects")]
    public Task<RequirementDefectsPageDTO> Defects(Guid requirementId,
        [FromQuery, Required, StringLength(450)] string projectId,
        [FromQuery, Range(0, int.MaxValue - 100)] int offset = 0,
        [FromQuery, Range(1, 100)] int limit = 30, CancellationToken ct = default)
        => traceability.ListDefectsAsync(projectId, requirementId, offset, limit, ct);

    [HttpPost("{requirementId:guid}/defects")]
    public Task<RequirementDefectDTO> LinkDefect(Guid requirementId,
        [FromQuery, Required, StringLength(450)] string projectId,
        [FromBody] LinkRequirementDefectRequest request, CancellationToken ct)
        => traceability.LinkDefectAsync(projectId, requirementId, request, ct);

    [HttpDelete("{requirementId:guid}/defects/{linkId}")]
    public async Task<IActionResult> UnlinkDefect(Guid requirementId, string linkId,
        [FromQuery, Required, StringLength(450)] string projectId,
        [FromQuery] Guid expectedEvidenceId, CancellationToken ct)
    {
        await traceability.UnlinkDefectAsync(projectId, requirementId, linkId, expectedEvidenceId, ct);
        return NoContent();
    }

    [HttpGet("{requirementId:guid}/graph")]
    public Task<TraceabilityGraphDTO> Graph(Guid requirementId,
        [FromQuery, Required, StringLength(450)] string projectId,
        [FromQuery, StringLength(20)] string section = "all",
        [FromQuery, Range(0, int.MaxValue - 100)] int offset = 0,
        [FromQuery, Range(1, 50)] int limit = 20,
        [FromQuery, Range(1, 5)] int depth = 2,
        [FromQuery, StringLength(64)] string? expectedGraphRevision = null,
        CancellationToken ct = default)
        => traceability.ReadGraphAsync(projectId, requirementId, section, offset, limit, depth,
            expectedGraphRevision, ct);

    [HttpGet("{requirementId:guid}/coverage")]
    public Task<RequirementCoverageDTO> Coverage(Guid requirementId,
        [FromQuery, Required, StringLength(450)] string projectId, CancellationToken ct)
        => traceability.ReadCoverageAsync(projectId, requirementId, ct);

    [HttpGet("{requirementId:guid}/impact")]
    public Task<RequirementImpactDTO> Impact(Guid requirementId,
        [FromQuery, Required, StringLength(450)] string projectId,
        [FromQuery, Range(1, 100)] int limit = 30, CancellationToken ct = default)
        => traceability.ReadImpactAsync(projectId, requirementId, limit, ct);

    [HttpGet("{requirementId:guid}/delivery")]
    public Task<RequirementDeliveryDTO> Delivery(Guid requirementId,
        [FromQuery, Required, StringLength(450)] string projectId, CancellationToken ct)
        => traceability.ReadDeliveryAsync(projectId, requirementId, ct);

    [HttpPost("{requirementId:guid}/delivery/decisions")]
    public Task<RequirementDeliveryDTO> DecideDelivery(Guid requirementId,
        [FromQuery, Required, StringLength(450)] string projectId,
        [FromBody] RequirementDeliveryDecisionRequest request, CancellationToken ct)
        => traceability.DecideDeliveryAsync(projectId, requirementId, request, ct);
}
