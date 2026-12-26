using Microsoft.EntityFrameworkCore;
using SynTrace.Application.Contracts.Authorization;
using Microsoft.Extensions.Diagnostics.HealthChecks;
using SynTrace.Infrastructure.Persistence.Context;

namespace SynTrace.Api.Health;

// Read-only deployment check. A fresh, migrated database with no companies is valid.
// Never repair roles, reseed removed grants, drop data or bypass authorization here.
public sealed class RbacReadinessCheck(SynTraceDbContext db) : IHealthCheck
{
    public async Task<HealthCheckResult> CheckHealthAsync(
        HealthCheckContext context, CancellationToken cancellationToken)
    {
        var pending = await db.Database.GetPendingMigrationsAsync(cancellationToken);
        if (pending.Any())
            return HealthCheckResult.Unhealthy("Database migrations are pending.");

        var employees = db.Employees.IgnoreQueryFilters().AsNoTracking();
        var roles = db.Roles.IgnoreQueryFilters().AsNoTracking();
        var assignments = db.UserRoles.AsNoTracking();

        // Identity role assignments have foreign keys to users and roles but do not
        // independently constrain both to the same company.
        var invalidAssignments = await (
            from assignment in assignments
            join employee in employees on assignment.UserId equals employee.Id
            join role in roles on assignment.RoleId equals role.Id
            where employee.CompanyId != role.CompanyId
            select assignment).AnyAsync(cancellationToken);
        if (invalidAssignments)
            return HealthCheckResult.Unhealthy("Cross-company role assignments exist.");

        var managerCompanies =
            from assignment in assignments
            join employee in employees on assignment.UserId equals employee.Id
            join role in roles on assignment.RoleId equals role.Id
            where employee.CompanyId == role.CompanyId &&
                EF.Functions.Collate(role.NormalizedName!, "Latin1_General_100_BIN2") == "MANAGER"
            select employee.CompanyId;

        if (await db.Companies.IgnoreQueryFilters().AsNoTracking()
            .AnyAsync(company => !managerCompanies.Contains(company.CompanyId), cancellationToken))
            return HealthCheckResult.Unhealthy("A company has no assigned manager.");

        // A manager is a recovery anchor only when the actual persisted grants
        // allow restoration. Never infer privileges from a title or repair data here.
        var managers = roles.Where(r => EF.Functions.Collate(r.NormalizedName!, "Latin1_General_100_BIN2") == "MANAGER");
        foreach (var key in new[] { PermissionKeys.Roles.ManagePermissions, PermissionKeys.Roles.DelegateAll,
                     PermissionKeys.Roles.Create, PermissionKeys.Employees.Create, PermissionKeys.Employees.AssignRoles })
        {
            if (await managers.AnyAsync(r => !db.RoleClaims.Any(c => c.RoleId == r.Id &&
                EF.Functions.Collate(c.ClaimType!, "Latin1_General_100_BIN2") == PermissionCatalog.ClaimType &&
                EF.Functions.Collate(c.ClaimValue!, "Latin1_General_100_BIN2") == key), cancellationToken))
                return HealthCheckResult.Unhealthy("A manager role lacks required recovery grants.");
        }

        // Verify the claim store is queryable as well. No grants are required on an
        // empty database or on custom roles whose permissions were explicitly cleared.
        _ = await db.RoleClaims.AsNoTracking().AnyAsync(cancellationToken);

        return HealthCheckResult.Healthy();
    }
}
