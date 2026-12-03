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
}
