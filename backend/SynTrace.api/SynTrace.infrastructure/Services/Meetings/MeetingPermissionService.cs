using Microsoft.EntityFrameworkCore;
using SynTrace.Application.Contracts.Authorization;
using SynTrace.Application.Contracts.Meetings;
using SynTrace.Infrastructure.Persistence.Context;

namespace SynTrace.Infrastructure.Services.Meetings;

public sealed class MeetingPermissionService(
    SynTraceDbContext db, IRolePermissionService rolePermissions) : IMeetingPermissionService
{
    // Check current role assignments in SQL, not role names or potentially stale JWT claims.
    public async Task<IReadOnlySet<string>> GetForEmployeeAsync(
        string companyId, string employeeId, CancellationToken ct)
    {
        var claims = await (from employee in db.Employees.AsNoTracking()
            join assignment in db.UserRoles.AsNoTracking() on employee.Id equals assignment.UserId
            join role in db.Roles.AsNoTracking() on assignment.RoleId equals role.Id
            join claim in db.RoleClaims.AsNoTracking() on role.Id equals claim.RoleId
            where employee.Id == employeeId && employee.CompanyId == companyId
                && role.CompanyId == companyId && claim.ClaimType == MeetingPermission.ClaimType
            select new { claim.ClaimType, claim.ClaimValue }).ToListAsync(ct);
        return claims.Where(c => string.Equals(c.ClaimType, MeetingPermission.ClaimType, StringComparison.Ordinal)
                && PermissionGrantRules.IsValidStoredGrant(c.ClaimType, c.ClaimValue))
            .Select(c => c.ClaimValue!).ToHashSet(StringComparer.Ordinal);
    }

    public async Task<IReadOnlyList<string>> GetForRoleAsync(string roleId, CancellationToken ct) =>
        MeetingKeys(await rolePermissions.GetForRoleAsync(roleId, ct));

    public async Task<IReadOnlyList<string>> ReplaceForRoleAsync(
        string roleId, IReadOnlyList<string> permissions, CancellationToken ct) =>
        MeetingKeys(await rolePermissions.ReplaceMeetingPermissionsAsync(roleId, permissions, null, ct));

    private static string[] MeetingKeys(RolePermissionSnapshot snapshot) =>
        snapshot.Permissions.Where(p => MeetingPermission.All.Contains(p, StringComparer.Ordinal)).ToArray();
}
