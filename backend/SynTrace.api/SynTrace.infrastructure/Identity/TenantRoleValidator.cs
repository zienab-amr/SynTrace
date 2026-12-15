using Microsoft.AspNetCore.Identity;
using Microsoft.EntityFrameworkCore;
using SynTrace.Domain.Entities;
using SynTrace.Infrastructure.Persistence.Context;

namespace SynTrace.Infrastructure.Identity;

public sealed class TenantRoleValidator(SynTraceDbContext db) : IRoleValidator<Role>
{
    internal static bool IsPlatformReserved(string? name) =>
        name is "ADMIN" or "PLATFORM ADMIN" or "PLATFORMADMIN" or "PLATFORM_ADMIN"
            or "PLATFORM-ADMIN" or "PLATFORM OPERATOR" or "PLATFORMOPERATOR" or "PLATFORM_OPERATOR";

    public async Task<IdentityResult> ValidateAsync(RoleManager<Role> manager, Role role)
    {
        if (string.IsNullOrWhiteSpace(role.CompanyId) || string.IsNullOrWhiteSpace(role.Name) || role.Name.Length > 256)
            return IdentityResult.Failed(new IdentityError { Code = "InvalidRole", Description = "A valid role name is required." });

        var normalizedName = manager.NormalizeKey(role.Name.Trim());
        if (IsPlatformReserved(normalizedName))
            return IdentityResult.Failed(new IdentityError { Code = "ReservedRole", Description = "Platform administration roles are not available inside organizations." });
        if (await db.Roles.AnyAsync(r =>
                r.CompanyId == role.CompanyId && r.NormalizedName == normalizedName && r.Id != role.Id))
            return IdentityResult.Failed(new IdentityError
            {
                Code = "DuplicateRole", Description = "This role already exists for this company."
            });

        return IdentityResult.Success;
    }
}
