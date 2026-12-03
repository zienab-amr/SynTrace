using System.ComponentModel.DataAnnotations;
using Microsoft.AspNetCore.Mvc;
using SynTrace.Api.Authorization;
using SynTrace.Application.Contracts.Authorization;

namespace SynTrace.Api.Controllers;

[ApiController]
[HasPermission(PermissionKeys.Roles.ManagePermissions)]
[ResponseCache(NoStore = true, Location = ResponseCacheLocation.None)]
[Route("api")]
public sealed class RolePermissionsController(IRolePermissionService permissions) : ControllerBase
{
    [HttpGet("permissions/catalog")]
    public IActionResult Catalog() => Ok(new
    {
        modules = PermissionCatalog.All.GroupBy(p => p.Module, StringComparer.Ordinal)
            .Select(module => new
            {
                module = module.Key,
                permissions = module.Select(p => new
                {
                    p.Key, p.Label, p.Description, p.RequiresCompanyAdmin,
                    assignable = PermissionGrantRules.IsAssignable(p.Key)
                }).ToArray()
            }).ToArray()
    });

    [HttpGet("roles/{roleId}/permissions")]
    public async Task<IActionResult> Get([StringLength(450, MinimumLength = 1)] string roleId, CancellationToken ct) =>
        Ok(await permissions.GetForRoleAsync(roleId, ct));

    public sealed record ReplacePermissionsRequest(
        [Required] string Mode,
        string? Module,
        [Required] IReadOnlyList<string> Permissions,
        [Required, StringLength(64, MinimumLength = 64)] string Revision);

    [HttpPut("roles/{roleId}/permissions")]
    public async Task<IActionResult> Put([StringLength(450, MinimumLength = 1)] string roleId,
        ReplacePermissionsRequest request, CancellationToken ct) =>
        Ok(await permissions.ReplaceForRoleAsync(roleId, request.Mode, request.Module,
            request.Permissions, request.Revision, ct));
}
