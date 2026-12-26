using Microsoft.EntityFrameworkCore;
using SynTrace.Application.Contracts.Authorization;
using SynTrace.Infrastructure.Persistence.Context;

namespace SynTrace.Infrastructure.Services.Authorization;

// Infrastructure-only reader for identities already established by a trusted caller.
// Not an authentication mechanism and not exposed by a public endpoint.
public sealed class EmployeePermissionReader(SynTraceDbContext db)
{
    // Only for trusted SignalR subscription identities; never accept these IDs from a client payload.
    public async Task<bool> CanReadProjectStatusAsync(
        string companyId, string employeeId, CancellationToken ct)
    {
        var snapshot = await LoadAsync(companyId, employeeId, ct);
        return snapshot is not null &&
            snapshot.Allows(PermissionKeys.Projects.Read) &&
            snapshot.Allows(PermissionKeys.GitHub.ReadActivity);
    }

    // Used only for notifications to the owner of an already persisted background job.
    public async Task<bool> CanReadAssistantHistoryAsync(string companyId, string employeeId, CancellationToken ct)
    {
        var snapshot = await LoadAsync(companyId, employeeId, ct);
        return snapshot is not null && snapshot.Allows(PermissionKeys.Assistant.ReadHistory);
    }

    internal async Task<EffectivePermissionSnapshot?> LoadAsync(
        string companyId, string employeeId, CancellationToken ct)
    {
        var assignedRoles =
            from assignment in db.UserRoles.AsNoTracking()
            join role in db.Roles.IgnoreQueryFilters().AsNoTracking() on assignment.RoleId equals role.Id
            where assignment.UserId == employeeId && role.CompanyId == companyId
            select new { assignment.UserId, RoleId = role.Id, role.Name, role.NormalizedName };

        // One SQL statement preserves employees without roles and roles without claims.
        // The explicit company joins are required because Identity tables are not tenant-owned query filters.
        var rows = await (
            from employee in db.Employees.IgnoreQueryFilters().AsNoTracking()
            join company in db.Companies.IgnoreQueryFilters().AsNoTracking() on employee.CompanyId equals company.CompanyId
            where employee.Id == employeeId && employee.CompanyId == companyId && company.SuspendedAtUtc == null
            join role in assignedRoles on employee.Id equals role.UserId into roleGroup
            from role in roleGroup.DefaultIfEmpty()
            join claim in db.RoleClaims.AsNoTracking()
                on role.RoleId equals claim.RoleId into claimGroup
            from claim in claimGroup.DefaultIfEmpty()
            select new
            {
                CompanyId = employee.CompanyId,
                EmployeeId = employee.Id,
                RoleId = (string?)role.RoleId,
                RoleName = (string?)role.Name,
                NormalizedName = (string?)role.NormalizedName,
                ClaimType = (string?)claim.ClaimType,
                ClaimValue = (string?)claim.ClaimValue
            }).ToListAsync(ct);

        if (rows.Count == 0 ||
            !string.Equals(rows[0].CompanyId, companyId, StringComparison.Ordinal) ||
            !string.Equals(rows[0].EmployeeId, employeeId, StringComparison.Ordinal))
            return null;

        var roles = rows.Where(row => row.RoleId is not null)
            .DistinctBy(row => row.RoleId, StringComparer.Ordinal)
            .Select(row => new EffectiveEmployeeRole(row.RoleId!, row.RoleName ?? string.Empty))
            .OrderBy(role => role.Id, StringComparer.Ordinal)
            .ToArray();

        var isCompanyManager = rows.Any(row => row.RoleId is not null &&
            string.Equals(row.NormalizedName, "MANAGER", StringComparison.Ordinal));

        var permissions = PermissionGrantRules.ResolveEffectiveGrants(
            isCompanyManager,
            rows.Where(row => row.RoleId is not null)
                .Select(row => (row.ClaimType, row.ClaimValue)));

        return new EffectivePermissionSnapshot(
            rows[0].CompanyId, rows[0].EmployeeId, isCompanyManager,
            Array.AsReadOnly(roles), permissions);
    }
}
