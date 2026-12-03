using System.Data;
using System.Security.Cryptography;
using System.Text.Json;
using Microsoft.AspNetCore.Identity;
using Microsoft.Data.SqlClient;
using Microsoft.EntityFrameworkCore;
using SynTrace.Application.Contracts;
using SynTrace.Application.Contracts.Authorization;
using SynTrace.Application.Exceptions;
using SynTrace.Domain.Entities;
using SynTrace.Domain.Interfaces;
using SynTrace.Infrastructure.Integrations.GitHub;
using SynTrace.Infrastructure.Persistence.Context;
using SynTrace.Infrastructure.Services.Authorization;
using SynTrace.Infrastructure.Services.Notifications;

namespace SynTrace.Infrastructure.Repositories;

public sealed class EmployeeRepository(
    SynTraceDbContext db, UserManager<Employee> users, ICurrentTenant tenant,
    ICurrentEmployee actor, ProjectIntegrationAccess access, NotificationPublisher notifications) : IEmployeeRepository
{
    private IQueryable<Employee> CompanyEmployees => db.Employees.Where(e => e.CompanyId == tenant.CompanyId);
    private IQueryable<Role> CompanyRoles => db.Roles.Where(r => r.CompanyId == tenant.CompanyId);

    public async Task<IdentityResult> CreateEmployeeAsync(Employee employee, string password,
        IReadOnlyList<string> roleIds, CancellationToken ct)
    {
        if (roleIds is null || roleIds.Count is < 1 or > 500 ||
            roleIds.Any(id => string.IsNullOrWhiteSpace(id) || id.Length > 450 || id != id.Trim()) ||
            roleIds.Distinct(StringComparer.Ordinal).Count() != roleIds.Count)
            throw new RequestFailureException(400, "Provide between 1 and 500 distinct valid role IDs.");

        var requested = roleIds.ToHashSet(StringComparer.Ordinal);
        try
        {
            await using var transaction = await db.Database.BeginTransactionAsync(IsolationLevel.Serializable, ct);

            await RequirePermissionAsync(employee, PermissionKeys.Employees.Create, ct);
            var authority = await RequirePermissionAsync(employee, PermissionKeys.Employees.AssignRoles, ct);

            var roles = await CompanyRoles.AsNoTracking()
                .Where(r => requested.Contains(r.Id)).ToListAsync(ct);

            // Match exact IDs after the SQL query as well (SQL collation can be case-insensitive).
            // Reject the entire request before creating an account if any role is missing.
            if (!requested.SetEquals(roles.Select(r => r.Id)))
                throw new RequestFailureException(404, "One or more roles were not found in this company.");
            await RequireDelegationAsync(authority, requested, ct);

            if (await users.FindByNameAsync(employee.UserName!) is not null)
                throw new RequestFailureException(409, "An account already exists for this email.");

            ct.ThrowIfCancellationRequested();
            var result = await users.CreateAsync(employee, password);
            if (!result.Succeeded)
                return result;

            // Identity's user creation and the assignments use the same scoped
            // SynTraceDbContext and participate in the same transaction.
            db.UserRoles.AddRange(roles.Select(role =>
                new IdentityUserRole<string> { UserId = employee.Id, RoleId = role.Id }));
            AuthorizationAudit.StageDelta(db, employee.CompanyId, actor.EmployeeId,
                "Authorization.EmployeeRolesChanged", "Employee", employee.Id,
                Array.Empty<string>(), requested);

            await db.SaveChangesAsync(ct);
            await transaction.CommitAsync(ct);
            return result;
        }
        catch (DbUpdateConcurrencyException)
        {
            throw new RequestFailureException(409, "Employee creation conflicted with a concurrent change. Refresh and retry.");
        }
        catch (DbUpdateException ex) when (ex.GetBaseException() is SqlException { Number: 1205 or 2601 or 2627 })
        {
            throw new RequestFailureException(409, "Employee creation conflicted with a concurrent change. Refresh and retry.");
        }
        catch (SqlException ex) when (ex.Number == 1205)
        {
            throw new RequestFailureException(409, "Employee creation conflicted with a concurrent change. Refresh and retry.");
        }
    }

    public async Task<IdentityResult> UpdateEmployeeAsync(Employee employee)
    {
        if (employee.CompanyId != tenant.CompanyId)
            throw new RequestFailureException(404, "Employee was not found.");

        if (employee.Id == actor.EmployeeId)
            return await users.UpdateAsync(employee);

        await using var transaction = await db.Database.BeginTransactionAsync(IsolationLevel.Serializable);
        await RequirePermissionAsync(employee, PermissionKeys.Employees.Update);
        var result = await users.UpdateAsync(employee);
        if (result.Succeeded)
            await transaction.CommitAsync();
        return result;
    }

    public async Task<IdentityResult> DeleteEmployeeAsync(Employee employee)
    {
        await using var transaction = await db.Database.BeginTransactionAsync(IsolationLevel.Serializable);
        var authority = await RequirePermissionAsync(employee, PermissionKeys.Employees.Delete);
        var assigned = await EmployeeRoles(employee.Id).AsNoTracking().ToListAsync();
        await RequireDelegationAsync(authority, assigned.Select(x => x.Role.Id), CancellationToken.None);
        if (assigned.Any(x => x.Role.NormalizedName == "MANAGER"))
            await RequireAnotherManagerAsync(employee.Id);

        try
        {
            var result = await users.DeleteAsync(employee);
            if (result.Succeeded)
            {
                AuthorizationAudit.StageDelta(db, employee.CompanyId, actor.EmployeeId,
                    "Authorization.EmployeeRolesChanged", "Employee", employee.Id,
                    assigned.Select(x => x.Role.Id), Array.Empty<string>(), statusCode: 204);
                await db.SaveChangesAsync();
                await transaction.CommitAsync();
            }
            return result;
        }
        catch (DbUpdateException)
        {
            throw new RequestFailureException(409, "Remove the employee's dependent records before deleting this account.");
        }
    }

    public async Task ChangeEmployeeRole(Employee employee, string role, string? previousRoleId = null)
    {
        await using var transaction = await db.Database.BeginTransactionAsync(IsolationLevel.Serializable);
        var authority = await RequirePermissionAsync(employee, PermissionKeys.Employees.AssignRoles);
        var target = await ResolveRoleAsync(role)
            ?? throw new RequestFailureException(404, "Role was not found in this company.");
        var current = await EmployeeRoles(employee.Id).ToListAsync();
        var previous = previousRoleId is null
            ? current.Count <= 1 ? current.SingleOrDefault() : throw new RequestFailureException(400, "Choose which assigned role to replace.")
            : current.SingleOrDefault(x => x.Role.Id == previousRoleId)
                ?? throw new RequestFailureException(404, "The employee does not have the selected role.");

        if (previous?.Role.Id == target.Id)
            return;
        await RequireDelegationAsync(authority,
            new[] { target.Id, previous?.Role.Id }.OfType<string>(), CancellationToken.None);

        if (previous is not null)
        {
            if (previous.Role.NormalizedName == "MANAGER")
                await RequireAnotherManagerAsync(employee.Id);

            db.UserRoles.Remove(previous.Assignment);
        }

        if (current.All(x => x.Role.Id != target.Id))
            db.UserRoles.Add(new IdentityUserRole<string> { UserId = employee.Id, RoleId = target.Id });

        var result = await users.UpdateSecurityStampAsync(employee);
        if (!result.Succeeded)
            throw new RequestFailureException(409, "The employee changed. Refresh and try again.");

        var now = DateTime.UtcNow;
        await db.RefreshTokens.Where(x => x.EmployeeId == employee.Id && x.RevokedOn == null)
            .ExecuteUpdateAsync(setters => setters.SetProperty(x => x.RevokedOn, now));
        var before = current.Select(x => x.Role.Id).ToArray();
        var after = before.Where(id => id != previous?.Role.Id).Append(target.Id);
        AuthorizationAudit.StageDelta(db, employee.CompanyId, actor.EmployeeId,
            "Authorization.EmployeeRolesChanged", "Employee", employee.Id, before, after);
        await db.SaveChangesAsync();
        await notifications.EmployeeRolesChangedAsync(employee.CompanyId, employee.Id, employee.SecurityStamp!, CancellationToken.None);
        await db.SaveChangesAsync();
        await transaction.CommitAsync();
    }

    public Task<List<Employee>> GetAllEmployeesAsync() =>
        CompanyEmployees.AsNoTracking().OrderBy(e => e.FirstName).ThenBy(e => e.LastName).ThenBy(e => e.Id).ToListAsync();

    public Task<Employee?> GetEmployeeByIdAsync(string employeeId) =>
        CompanyEmployees.SingleOrDefaultAsync(e => e.Id == employeeId);

    public Task<string?> GetCurrentCompanyNameAsync(CancellationToken ct)
    {
        var companyId = tenant.CompanyId;
        var employeeId = actor.EmployeeId;
        // Resolve the company through the actual authenticated employee in SQL.
        // No company ID or company name is accepted from the profile payload.
        return (from employee in db.Employees.AsNoTracking()
                join company in db.Companies.AsNoTracking()
                    on employee.CompanyId equals company.CompanyId
                where employee.Id == employeeId && employee.CompanyId == companyId
                select company.CompanyName).SingleOrDefaultAsync(ct);
    }

    public Task<List<Employee>> GetEmployeesByNameAsync(string name)
    {
        var normalized = name.Trim().ToUpperInvariant();
        return CompanyEmployees.AsNoTracking()
            .Where(e => e.FirstName.ToUpper().Contains(normalized) || e.LastName.ToUpper().Contains(normalized))
            .OrderBy(e => e.FirstName).ThenBy(e => e.LastName).ThenBy(e => e.Id).ToListAsync();
    }

    public async Task<IList<Employee>> GetEmployeesByRoleAsync(string role)
    {
        var target = await ResolveRoleAsync(role);
        if (target is null)
            return [];

        return await (from employee in CompanyEmployees.AsNoTracking()
                      join assignment in db.UserRoles on employee.Id equals assignment.UserId
                      where assignment.RoleId == target.Id
                      orderby employee.FirstName, employee.LastName, employee.Id
                      select employee).ToListAsync();
    }

    public async Task<ILookup<string, Role>> GetRolesForEmployeesAsync(string[] employeeIds)
    {
        var roles = await (from employee in CompanyEmployees.AsNoTracking()
                           join assignment in db.UserRoles on employee.Id equals assignment.UserId
                           join role in CompanyRoles.AsNoTracking() on assignment.RoleId equals role.Id
                           where employeeIds.Contains(employee.Id)
                           orderby role.NormalizedName
                           select new { employee.Id, Role = role }).ToListAsync();
        return roles.ToLookup(x => x.Id, x => x.Role);
    }

    public async Task<EmployeeRoleSet> GetAssignedRoleSetAsync(string employeeId, CancellationToken ct)
    {
        var companyId = tenant.CompanyId;
        await using var transaction = await db.Database.BeginTransactionAsync(IsolationLevel.Serializable, ct);

        await access.RequirePermissionAsync(companyId, actor.EmployeeId, PermissionKeys.Employees.AssignRoles, ct);

        var employee = await CompanyEmployees.AsNoTracking()
            .Where(e => e.Id == employeeId)
            .Select(e => new { e.Id, e.CompanyId, e.ConcurrencyStamp })
            .SingleOrDefaultAsync(ct)
            ?? throw new RequestFailureException(404, "Employee was not found.");

        var roles = await (from assignment in db.UserRoles.AsNoTracking()
                           join role in CompanyRoles.AsNoTracking() on assignment.RoleId equals role.Id
                           where assignment.UserId == employee.Id
                           select new AssignedEmployeeRole(role.Id, role.Name)).ToArrayAsync(ct);

        var ordered = roles.OrderBy(role => role.Id, StringComparer.Ordinal).ToArray();
        var revision = ComputeRoleSetRevision(employee.CompanyId, employee.Id,
            employee.ConcurrencyStamp, ordered.Select(role => role.Id));

        await transaction.CommitAsync(ct);
        return new EmployeeRoleSet(employee.Id, Array.AsReadOnly(ordered), revision);
    }

    public async Task<EmployeeRoleSet> ReplaceAssignedRoleSetAsync(string employeeId,
        IReadOnlyList<string> roleIds, string revision, CancellationToken ct)
    {
        // Validate the entire requested set before touching any assignments.
        if (roleIds is null || roleIds.Count > 500 ||
            roleIds.Any(id => string.IsNullOrWhiteSpace(id) || id.Length > 450 || id != id.Trim()) ||
            roleIds.Distinct(StringComparer.Ordinal).Count() != roleIds.Count)
            throw new RequestFailureException(400, "Provide up to 500 distinct valid role IDs.");

        if (revision is null || revision.Length != 64 || !revision.All(Uri.IsHexDigit))
            throw new RequestFailureException(400, "A valid role-set revision is required.");

        var requested = roleIds.ToHashSet(StringComparer.Ordinal);

        try
        {
            await using var transaction = await db.Database.BeginTransactionAsync(IsolationLevel.Serializable, ct);
            var companyId = tenant.CompanyId;

            // Recheck the actor in the write transaction, not from a cached permission snapshot.
            var authority = await access.RequirePermissionAsync(companyId, actor.EmployeeId,
                PermissionKeys.Employees.AssignRoles, ct);

            var employee = await CompanyEmployees.SingleOrDefaultAsync(e => e.Id == employeeId, ct)
                ?? throw new RequestFailureException(404, "Employee was not found.");

            var current = await EmployeeRoles(employee.Id).ToListAsync(ct);
            var currentIds = current.Select(x => x.Role.Id).ToHashSet(StringComparer.Ordinal);
            var currentRevision = ComputeRoleSetRevision(employee.CompanyId, employee.Id,
                employee.ConcurrencyStamp, currentIds);

            if (!string.Equals(revision, currentRevision, StringComparison.Ordinal))
                throw new RequestFailureException(409, "The employee's assigned roles changed. Refresh and try again.");

            var targets = requested.Count == 0
                ? new List<Role>()
                : await CompanyRoles.AsNoTracking().Where(r => requested.Contains(r.Id)).ToListAsync(ct);

            // SQL collation may be case-insensitive. Match actual IDs exactly in memory as well.
            if (!requested.SetEquals(targets.Select(r => r.Id)))
                throw new RequestFailureException(404, "One or more roles were not found in this company.");

            await RequireDelegationAsync(authority, currentIds.Except(requested, StringComparer.Ordinal)
                .Concat(requested.Except(currentIds, StringComparer.Ordinal)), ct);
            if (current.Any(x => x.Role.NormalizedName == "MANAGER") &&
                !targets.Any(r => r.NormalizedName == "MANAGER"))
                await RequireAnotherManagerAsync(employee.Id, ct);

            if (!currentIds.SetEquals(requested))
            {
                db.UserRoles.RemoveRange(current.Where(x => !requested.Contains(x.Role.Id))
                    .Select(x => x.Assignment));
                db.UserRoles.AddRange(targets.Where(r => !currentIds.Contains(r.Id))
                    .Select(r => new IdentityUserRole<string> { UserId = employee.Id, RoleId = r.Id }));

                // Preserve the existing security-stamp and refresh-token revocation semantics.
                // The user update and all role changes participate in this same transaction.
                var result = await users.UpdateSecurityStampAsync(employee);
                if (!result.Succeeded)
                    throw new RequestFailureException(409, "The employee changed. Refresh and try again.");

                var now = DateTime.UtcNow;
                await db.RefreshTokens.Where(x => x.EmployeeId == employee.Id && x.RevokedOn == null)
                    .ExecuteUpdateAsync(setters => setters.SetProperty(x => x.RevokedOn, now), ct);
                AuthorizationAudit.StageDelta(db, employee.CompanyId, actor.EmployeeId,
                    "Authorization.EmployeeRolesChanged", "Employee", employee.Id, currentIds, requested);
                await db.SaveChangesAsync(ct);
                await notifications.EmployeeRolesChangedAsync(employee.CompanyId, employee.Id, employee.SecurityStamp!, ct);
                await db.SaveChangesAsync(ct);
            }

            var roles = targets.OrderBy(r => r.Id, StringComparer.Ordinal)
                .Select(r => new AssignedEmployeeRole(r.Id, r.Name)).ToArray();
            var nextRevision = ComputeRoleSetRevision(employee.CompanyId, employee.Id,
                employee.ConcurrencyStamp, roles.Select(r => r.Id));

            await transaction.CommitAsync(ct);
            return new EmployeeRoleSet(employee.Id, Array.AsReadOnly(roles), nextRevision);
        }
        catch (DbUpdateConcurrencyException)
        {
            throw new RequestFailureException(409, "The employee changed. Refresh and try again.");
        }
        catch (DbUpdateException ex) when (ex.InnerException is SqlException { Number: 1205 or 2601 or 2627 })
        {
            throw new RequestFailureException(409, "A concurrent role update occurred. Refresh and try again.");
        }
        catch (SqlException ex) when (ex.Number == 1205)
        {
            throw new RequestFailureException(409, "A concurrent role update occurred. Refresh and try again.");
        }
    }

    // Opaque, deterministic edit token; no raw Identity stamp is exposed.
    // Include the canonical role IDs so a changed assignment set also changes its revision.
    private static string ComputeRoleSetRevision(string companyId, string employeeId,
        string? concurrencyStamp, IEnumerable<string> roleIds)
    {
        var parts = new string?[] { companyId, employeeId, concurrencyStamp }
            .Concat(roleIds.OrderBy(id => id, StringComparer.Ordinal));
        return Convert.ToHexString(SHA256.HashData(JsonSerializer.SerializeToUtf8Bytes(parts)));
    }

    private async Task<Role?> ResolveRoleAsync(string role)
    {
        var byId = await CompanyRoles.AsNoTracking().SingleOrDefaultAsync(x => x.Id == role);
        if (byId is not null)
            return byId;

        var normalized = users.NormalizeName(role.Trim());
        return await CompanyRoles.AsNoTracking().SingleOrDefaultAsync(x => x.NormalizedName == normalized);
    }

    private IQueryable<EmployeeRole> EmployeeRoles(string employeeId) =>
        from assignment in db.UserRoles
        join role in CompanyRoles on assignment.RoleId equals role.Id
        where assignment.UserId == employeeId
        select new EmployeeRole { Assignment = assignment, Role = role };

    private async Task<EffectivePermissionSnapshot> RequirePermissionAsync(Employee employee,
        string permission, CancellationToken ct = default)
    {
        if (employee.CompanyId != tenant.CompanyId)
            throw new RequestFailureException(404, "Employee was not found.");
        return await access.RequirePermissionAsync(tenant.CompanyId, actor.EmployeeId, permission, ct);
    }

    private async Task RequireDelegationAsync(EffectivePermissionSnapshot authority,
        IEnumerable<string> roleIds, CancellationToken ct)
    {
        var ids = roleIds.Distinct(StringComparer.Ordinal).ToArray();
        if (ids.Length == 0 || authority.Allows(PermissionKeys.Roles.DelegateAll))
            return;
        var claims = await (from role in CompanyRoles.AsNoTracking()
            join claim in db.RoleClaims.AsNoTracking() on role.Id equals claim.RoleId
            where ids.Contains(role.Id)
            select new { claim.ClaimType, claim.ClaimValue }).ToListAsync(ct);
        var grants = claims.Where(c => PermissionGrantRules.IsValidStoredGrant(c.ClaimType, c.ClaimValue))
            .Select(c => c.ClaimValue!);
        if (!PermissionGrantRules.CanDelegate(authority, grants))
            throw new RequestFailureException(403, "One or more roles exceed your delegation authority.");
    }

    private async Task RequireAnotherManagerAsync(string employeeId, CancellationToken ct = default)
    {
        var exists = await (from employee in CompanyEmployees
                            join assignment in db.UserRoles on employee.Id equals assignment.UserId
                            join role in CompanyRoles on assignment.RoleId equals role.Id
                            where employee.Id != employeeId && role.NormalizedName == "MANAGER"
                            select employee.Id).AnyAsync(ct);
        if (!exists)
            throw new RequestFailureException(409, "The company must keep at least one manager.");
    }

    private sealed class EmployeeRole
    {
        public required IdentityUserRole<string> Assignment { get; init; }
        public required Role Role { get; init; }
    }
}
