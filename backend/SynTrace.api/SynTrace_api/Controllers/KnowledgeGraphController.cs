using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;
using SynTrace.Api.Authorization;
using SynTrace.Application.Contracts.Authorization;
using SynTrace.Application.DTOs.Requests;
using SynTrace.Infrastructure.Services.Knowledge;

namespace SynTrace.Api.Controllers;

[ApiController]
[Authorize]
[HasPermission(PermissionKeys.KnowledgeGraph.Read)]
[ResponseCache(NoStore = true, Location = ResponseCacheLocation.None)]
[Route("api/knowledge-graph")]
public sealed class KnowledgeGraphController(KnowledgeGraphReadService graph) : ControllerBase
{
    [HttpGet]
    public async Task<IActionResult> Read([FromQuery] KnowledgeGraphQuery query, CancellationToken ct)
    {
        var result = await graph.ReadAsync(query, null, ct);
        return StatusCode(result.State == "unavailable" ? 503 : 200, result);
    }

    [HttpGet("neighbors")]
    public async Task<IActionResult> Neighbors([FromQuery] string nodeId, [FromQuery] KnowledgeGraphQuery query,
        CancellationToken ct)
    {
        if (string.IsNullOrWhiteSpace(nodeId)) return BadRequest(new { message = "nodeId is required." });
        var result = await graph.ReadAsync(query, nodeId, ct);
        return StatusCode(result.State == "unavailable" ? 503 : 200, result);
    }
}
