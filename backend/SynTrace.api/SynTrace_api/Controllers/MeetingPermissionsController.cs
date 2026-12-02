using System.ComponentModel.DataAnnotations;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;
using SynTrace.Application.Contracts.Authorization;
using SynTrace.Application.Contracts.Meetings;
using SynTrace.Infrastructure.Integrations.GitHub;

namespace SynTrace.Api.Controllers;

[ApiController]
[Authorize(Policy = CurrentCompanyAdminHandler.Policy)]
[ResponseCache(NoStore = true, Location = ResponseCacheLocation.None)]
[Route("api/roles/{roleId}/meeting-permissions")]
public sealed class MeetingPermissionsController(IRolePermissionService permissions) : ControllerBase
{
    public sealed record ReplacePermissionsRequest(
        [Required] IReadOnlyList<string> Permissions,
        [StringLength(64, MinimumLength = 64)] string? Revision = null);

    [HttpGet]
    public async Task<IActionResult> Get(string roleId, CancellationToken ct)
    {
        var result = await permissions.GetForRoleAsync(roleId, ct);
        return Ok(new
        {
            permissions = MeetingKeys(result),
            available = MeetingPermission.All,
            result.Revision
        });
    }

    [HttpPut]
    public async Task<IActionResult> Put(string roleId, ReplacePermissionsRequest request, CancellationToken ct)
    {
        var result = await permissions.ReplaceMeetingPermissionsAsync(roleId, request.Permissions, request.Revision, ct);
        return Ok(new { permissions = MeetingKeys(result), result.Revision });
    }

    private static string[] MeetingKeys(RolePermissionSnapshot snapshot) =>
        snapshot.Permissions.Where(p => MeetingPermission.All.Contains(p, StringComparer.Ordinal)).ToArray();
}
