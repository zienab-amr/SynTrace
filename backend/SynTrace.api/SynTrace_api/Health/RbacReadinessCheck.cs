using Microsoft.EntityFrameworkCore;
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

        var adminCompanies =
            from assignment in assignments
            join employee in employees on assignment.UserId equals employee.Id
            join role in roles on assignment.RoleId equals role.Id
            where employee.CompanyId == role.CompanyId &&
                EF.Functions.Collate(role.NormalizedName!, "Latin1_General_100_BIN2") == "ADMIN"
            select employee.CompanyId;

        if (await db.Companies.IgnoreQueryFilters().AsNoTracking()
            .AnyAsync(company => !adminCompanies.Contains(company.CompanyId), cancellationToken))
            return HealthCheckResult.Unhealthy("A company has no assigned administrator.");

        // Verify the claim store is queryable as well. No grants are required on an
        // empty database or on custom roles whose permissions were explicitly cleared.
        _ = await db.RoleClaims.AsNoTracking().AnyAsync(cancellationToken);

        return HealthCheckResult.Healthy();
    }
}
