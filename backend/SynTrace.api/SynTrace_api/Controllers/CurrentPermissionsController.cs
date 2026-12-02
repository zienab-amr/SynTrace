using System.Security.Claims;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;
using SynTrace.Application.Contracts.Authorization;
using SynTrace.Application.DTOs.Responses;

namespace SynTrace.Api.Controllers;

[ApiController]
[Authorize]
[Route("api/permissions")]
[ResponseCache(NoStore = true, Location = ResponseCacheLocation.None)]
public sealed class CurrentPermissionsController(IEffectivePermissionService permissions) : ControllerBase
{
    [HttpGet("me")]
    public async Task<ActionResult<CurrentPermissionsResponseDTO>> Me(CancellationToken ct)
    {
        var snapshot = await permissions.ResolveCurrentAsync(ct);
        if (snapshot is null ||
            !string.Equals(snapshot.CompanyId, User.FindFirstValue("CompanyId"), StringComparison.Ordinal) ||
            !string.Equals(snapshot.EmployeeId, User.FindFirstValue(ClaimTypes.NameIdentifier), StringComparison.Ordinal))
            return Unauthorized();

        // No role or permission is required to inspect the caller's own authorization state.
        // Never accept a company or employee identifier supplied by the client.
        return Ok(CurrentPermissionsResponseDTO.From(snapshot));
    }
}
