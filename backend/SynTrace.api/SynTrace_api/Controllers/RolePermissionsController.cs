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
                    p.Key, p.Label, p.RequiresCompanyAdmin,
                    assignable = PermissionGrantRules.IsAssignable(p.Key)
                }).ToArray()
            }).ToArray()
    });

    [HttpGet("roles/{roleId}/permissions")]
    public async Task<IActionResult> Get([StringLength(450, MinimumLength = 1)] string roleId, CancellationToken ct) =>
        Ok(await permissions.GetForRoleAsync(roleId, ct));
}
