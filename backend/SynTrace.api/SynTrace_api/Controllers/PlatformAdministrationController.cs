using System.Security.Claims;
using System.ComponentModel.DataAnnotations;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;
using Microsoft.AspNetCore.RateLimiting;
using SynTrace.Api.Authorization;
using SynTrace.Application.DTOs.Requests;
using SynTrace.Infrastructure.Services.Platform;

namespace SynTrace.Api.Controllers;

[ApiController]
[Authorize(Policy = PlatformOperatorAuthenticationHandler.PolicyName)]
[EnableRateLimiting("platform-admin")]
[ResponseCache(NoStore = true, Location = ResponseCacheLocation.None)]
[Route("api/platform")]
public sealed class PlatformAdministrationController(PlatformOrganizationService organizations) : ControllerBase
{
    [HttpGet("organizations")]
    public async Task<IActionResult> List([FromQuery] PlatformOrganizationQuery query, CancellationToken ct)
        => Ok(await organizations.ListAsync(query, ct));

    [HttpGet("organizations/{companyId}")]
    public async Task<IActionResult> Detail(string companyId, CancellationToken ct)
        => Ok(await organizations.DetailAsync(companyId, ct));

    [HttpPut("organizations/{companyId}/status")]
    public async Task<IActionResult> ChangeStatus(string companyId, SetOrganizationStatusRequest request, CancellationToken ct)
        => Ok(await organizations.SetStatusAsync(companyId,
            User.FindFirstValue(PlatformOperatorAuthenticationHandler.OperatorClaim)!, request, ct));

    [HttpGet("audit")]
    public async Task<IActionResult> Audit([FromQuery, StringLength(450)] string? companyId,
        [FromQuery, Range(0, int.MaxValue - 100)] int offset = 0,
        [FromQuery, Range(1, 100)] int limit = 30, CancellationToken ct = default)
        => Ok(await organizations.AuditAsync(companyId, offset, limit, ct));
}
