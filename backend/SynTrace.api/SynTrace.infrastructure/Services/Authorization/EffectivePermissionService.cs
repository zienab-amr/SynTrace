using System.Security.Claims;
using Microsoft.AspNetCore.Http;
using Microsoft.EntityFrameworkCore;
using SynTrace.Application.Contracts.Authorization;
using SynTrace.Infrastructure.Persistence.Context;

namespace SynTrace.Infrastructure.Services.Authorization;

public sealed class EffectivePermissionService(
    SynTraceDbContext db,
    IHttpContextAccessor httpContextAccessor) : IEffectivePermissionService
{
    // Scoped to the request by DI. Never store these grants in a shared or persistent cache.
    private readonly SemaphoreSlim _resolutionGate = new(1, 1);
    private ResolvedRequest? _resolved;

    private sealed record ResolvedRequest(
        HttpContext Context, ClaimsPrincipal Principal, string CompanyId, string EmployeeId,
        EffectivePermissionSnapshot? Snapshot);

    public async Task<EffectivePermissionSnapshot?> ResolveCurrentAsync(CancellationToken ct)
    {
        var context = httpContextAccessor.HttpContext;
        var principal = context?.User;
        if (principal?.Identity?.IsAuthenticated != true)
            return null;

        // Identity comes from the authenticated principal, never request input or JWT role names.
        var companyId = principal.FindFirstValue("CompanyId");
        var employeeId = principal.FindFirstValue(ClaimTypes.NameIdentifier);
        if (string.IsNullOrWhiteSpace(companyId) || string.IsNullOrWhiteSpace(employeeId))
            return null;

        if (context is null)
            return null;

        using var cancellation = CancellationTokenSource.CreateLinkedTokenSource(ct, context.RequestAborted);
        var requestCt = cancellation.Token;
        await _resolutionGate.WaitAsync(requestCt);
        try
        {
            requestCt.ThrowIfCancellationRequested();

            // Recheck the principal after waiting; never reuse a snapshot for another identity.
            bool IsSameCaller() =>
                ReferenceEquals(httpContextAccessor.HttpContext, context) &&
                ReferenceEquals(context.User, principal) &&
                principal.Identity?.IsAuthenticated == true &&
                string.Equals(principal.FindFirstValue("CompanyId"), companyId, StringComparison.Ordinal) &&
                string.Equals(principal.FindFirstValue(ClaimTypes.NameIdentifier), employeeId, StringComparison.Ordinal);

            if (!IsSameCaller())
                return null;

            if (_resolved is { } resolved)
            {
                return ReferenceEquals(resolved.Context, context) &&
                    ReferenceEquals(resolved.Principal, principal) &&
                    string.Equals(resolved.CompanyId, companyId, StringComparison.Ordinal) &&
                    string.Equals(resolved.EmployeeId, employeeId, StringComparison.Ordinal)
                    ? resolved.Snapshot
                    : null;
            }

            // Serialize the first load, including a negative result. A database exception or
            // cancellation propagates without creating a usable grant snapshot.
            var snapshot = await LoadAsync(companyId, employeeId, requestCt);
            requestCt.ThrowIfCancellationRequested();
            if (!IsSameCaller())
                return null;

            _resolved = new ResolvedRequest(context, principal, companyId, employeeId, snapshot);
            return snapshot;
        }
        finally
        {
            _resolutionGate.Release();
        }
    }

    private async Task<EffectivePermissionSnapshot?> LoadAsync(
        string companyId, string employeeId, CancellationToken ct)
    {
        var assignedRoles =
            from assignment in db.UserRoles.AsNoTracking()
            join role in db.Roles.AsNoTracking() on assignment.RoleId equals role.Id
            where assignment.UserId == employeeId && role.CompanyId == companyId
            select new { assignment.UserId, RoleId = role.Id, role.Name, role.NormalizedName };

        // One SQL statement preserves employees without roles and roles without claims.
        // The explicit company joins are required because Identity tables are not tenant-owned query filters.
        var rows = await (
            from employee in db.Employees.AsNoTracking()
            join company in db.Companies.AsNoTracking() on employee.CompanyId equals company.CompanyId
            where employee.Id == employeeId && employee.CompanyId == companyId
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

        if (rows.Count == 0)
            return null;

        var roles = rows.Where(row => row.RoleId is not null)
            .DistinctBy(row => row.RoleId, StringComparer.Ordinal)
            .Select(row => new EffectiveEmployeeRole(row.RoleId!, row.RoleName ?? string.Empty))
            .OrderBy(role => role.Id, StringComparer.Ordinal)
            .ToArray();

        var isCompanyAdmin = rows.Any(row => row.RoleId is not null &&
            string.Equals(row.NormalizedName, "ADMIN", StringComparison.Ordinal));

        var permissions = PermissionGrantRules.ResolveEffectiveGrants(
            isCompanyAdmin,
            rows.Where(row => row.RoleId is not null)
                .Select(row => (row.ClaimType, row.ClaimValue)));

        return new EffectivePermissionSnapshot(
            rows[0].CompanyId, rows[0].EmployeeId, isCompanyAdmin,
            Array.AsReadOnly(roles), permissions);
    }
}
