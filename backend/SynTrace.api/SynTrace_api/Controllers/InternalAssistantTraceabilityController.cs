using System.Security.Cryptography;
using System.Text;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;
using Microsoft.Extensions.Options;
using Microsoft.Data.SqlClient;
using SynTrace.Application.DTOs.Requests;
using SynTrace.Application.Exceptions;
using SynTrace.Infrastructure.Options;
using SynTrace.Infrastructure.Services.Knowledge;
using SynTrace.Infrastructure.Services.Assistant;

namespace SynTrace.Api.Controllers;

// Read-only callback for the trusted AI service. The shared internal credential
// is a service trust boundary, never a user authentication token.
[ApiController]
[AllowAnonymous]
[ResponseCache(NoStore = true, Location = ResponseCacheLocation.None)]
[Route("api/internal/traceability/assistant")]
public sealed class InternalAssistantTraceabilityController(RequirementTraceabilityReadService traceability,
    IOptions<AiServiceOptions> options, AssistantTraceabilityGrant grants) : ControllerBase
{
    [HttpPost("read")]
    [RequestSizeLimit(16384)]
    public async Task<IActionResult> Read(AssistantTraceabilityReadRequest request, CancellationToken ct)
    {
        var expected = options.Value.ApiKey;
        if (string.IsNullOrWhiteSpace(expected) ||
            !Request.Headers.TryGetValue("X-Internal-Api-Key", out var supplied) || supplied.Count != 1 ||
            !CryptographicOperations.FixedTimeEquals(SHA256.HashData(Encoding.UTF8.GetBytes(expected)),
                SHA256.HashData(Encoding.UTF8.GetBytes(supplied.ToString()))))
            return Unauthorized();
        if (!options.Value.EnableSynTraceProjectScope && !options.Value.EnableMeetingContract)
            return StatusCode(403, new { code = "traceability_assistant_disabled" });
        if (!Request.Headers.TryGetValue("X-Traceability-Grant", out var grant) || grant.Count != 1 ||
            !grants.Allows(grant.ToString(), request))
            return StatusCode(403, new { code = "traceability_grant_invalid" });
        try { return Ok(await traceability.ReadForAssistantAsync(request, ct)); }
        catch (RequestFailureException ex) { return Problem(statusCode: ex.StatusCode, detail: ex.Message); }
        catch (SqlException ex) when (ex.Number is 1205 or 1222)
        { return Conflict(new { code = "traceability_read_busy" }); }
    }
}
