using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;
using SynTrace.Api.Authorization;
using SynTrace.Application.Contracts.Authorization;
using SynTrace.Application.DTOs.Requests;
using SynTrace.Infrastructure.Services;

namespace SynTrace.Api.Controllers;

[ApiController]
[Authorize]
[HasPermission(PermissionKeys.Dashboard.Read)]
[ResponseCache(NoStore = true, Location = ResponseCacheLocation.None)]
[Route("api/dashboard")]
public sealed class DashboardController(DashboardStatisticsService statistics) : ControllerBase
{
    [HttpGet("statistics")]
    public async Task<IActionResult> GetStatistics([FromQuery] DashboardStatisticsQuery query, CancellationToken ct)
        => Ok(await statistics.GetAsync(query, ct));
}
