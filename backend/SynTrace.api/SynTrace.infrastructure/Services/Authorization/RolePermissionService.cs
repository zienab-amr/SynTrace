using System.Data;
using System.Security.Cryptography;
using System.Text.Json;
using Microsoft.AspNetCore.Identity;
using Microsoft.Data.SqlClient;
using Microsoft.EntityFrameworkCore;
using SynTrace.Application.Contracts;
using SynTrace.Application.Contracts.Authorization;
using SynTrace.Application.Contracts.Meetings;
using SynTrace.Application.Exceptions;
using SynTrace.Domain.Entities;
using SynTrace.Infrastructure.Integrations.GitHub;
using SynTrace.Infrastructure.Persistence.Context;
using SynTrace.Infrastructure.Services.Notifications;

namespace SynTrace.Infrastructure.Services.Authorization;

public sealed class RolePermissionService(
    SynTraceDbContext db, ICurrentTenant tenant, ICurrentEmployee actor,
    ProjectIntegrationAccess access, NotificationPublisher notifications) : IRolePermissionService
{
    public async Task<RolePermissionSnapshot> GetForRoleAsync(string roleId, CancellationToken ct)
    {
        await using var tx = await db.Database.BeginTransactionAsync(IsolationLevel.Serializable, ct);
        var role = await RequireRoleAsync(roleId, ct);
        var claims = await ReadClaimsAsync(role.Id, ct);
        var snapshot = CreateSnapshot(role, claims);
        await tx.CommitAsync(ct);
        return snapshot;
    }

    public Task<RolePermissionSnapshot> ReplaceForRoleAsync(string roleId, string mode, string? module,
        IReadOnlyList<string> permissions, string revision, CancellationToken ct)
    {
        if (mode == "Full" && module is null)
            return ReplaceAsync(roleId, null, permissions, revision, requireRevision: true, ct);
        if (mode == "Module" && module is not null &&
            PermissionCatalog.All.Any(p => string.Equals(p.Module, module, StringComparison.Ordinal)))
            return ReplaceAsync(roleId, module, permissions, revision, requireRevision: true, ct);
        throw new RequestFailureException(400, "Use mode Full without a module or Module with a catalog module.");
    }

    public Task<RolePermissionSnapshot> ReplaceMeetingPermissionsAsync(string roleId,
        IReadOnlyList<string> permissions, string? revision, CancellationToken ct)
    {
        // Old clients sent meeting-only lists without a revision. Keep that wire contract;
        // callers supplying a revision get the same optimistic concurrency check as the new API.
        if (permissions is null || permissions.Count > MeetingPermission.All.Count ||
            permissions.Any(p => !MeetingPermission.All.Contains(p, StringComparer.Ordinal)))
            throw new RequestFailureException(400, "Unknown meeting permission.");
        return ReplaceAsync(roleId, "Meetings", permissions.Distinct(StringComparer.Ordinal).ToArray(),
            revision, requireRevision: false, ct);
    }

    private async Task<RolePermissionSnapshot> ReplaceAsync(string roleId, string? module,
        IReadOnlyList<string> permissions, string? revision, bool requireRevision, CancellationToken ct)
    {
        if ((requireRevision || revision is not null) &&
            (revision is null || revision.Length != 64 || !revision.All(Uri.IsHexDigit)))
            throw new RequestFailureException(400, "A valid permission revision is required.");
        if (permissions is null || permissions.Count > PermissionCatalog.All.Count)
            throw new RequestFailureException(400, "Invalid permission list.");

        var requested = new HashSet<string>(StringComparer.Ordinal);
        foreach (var key in permissions)
        {
            var definition = PermissionCatalog.Find(key);
            if (definition is null ||
                (module is not null && !string.Equals(definition.Module, module, StringComparison.Ordinal)))
                throw new RequestFailureException(400, "Unknown or out-of-module permission.");
            if (!requested.Add(key))
                throw new RequestFailureException(400, "Duplicate permission.");
        }

        try
        {
            await using var tx = await db.Database.BeginTransactionAsync(IsolationLevel.Serializable, ct);
            var role = await RequireRoleAsync(roleId, ct);
            var current = await db.RoleClaims
                .Where(c => c.RoleId == role.Id &&
                    (c.ClaimType == PermissionCatalog.ClaimType || c.ClaimType == MeetingPermission.ClaimType))
                .OrderBy(c => c.Id).ToListAsync(ct);
            var before = CreateSnapshot(role, current.Select(c => new StoredPermissionClaim(c.Id, c.ClaimType, c.ClaimValue)));
            var actorSnapshot = await access.RequirePermissionAsync(role.CompanyId, actor.EmployeeId,
                PermissionKeys.Roles.ManagePermissions, ct);
            var next = before.Permissions.Where(key => module is not null &&
                    !string.Equals(PermissionCatalog.Find(key)!.Module, module, StringComparison.Ordinal))
                .Concat(requested).ToHashSet(StringComparer.Ordinal);
            var changedKeys = before.Permissions.Except(next, StringComparer.Ordinal)
                .Concat(next.Except(before.Permissions, StringComparer.Ordinal));
            if (!PermissionGrantRules.CanDelegate(actorSnapshot, changedKeys))
                throw new RequestFailureException(403, "You cannot change grants outside your delegation authority.");

            // The original manager role is a recovery anchor, not a business authorization rule.
            // Never remove its ability to restore and assign organization permissions.
            if (role.NormalizedName == "MANAGER" && !new[] { PermissionKeys.Roles.ManagePermissions,
                    PermissionKeys.Roles.DelegateAll, PermissionKeys.Roles.Create,
                    PermissionKeys.Employees.Create, PermissionKeys.Employees.AssignRoles }.All(next.Contains))
                throw new RequestFailureException(409, "The recovery role must retain organization access recovery permissions.");
            if (revision is not null && !string.Equals(before.Revision, revision, StringComparison.Ordinal))
                throw new RequestFailureException(409, "Role permissions changed; refresh and retry.");

            // Only change assignable grants in the selected scope. Preserve other modules,
            // unrelated Identity claims and unrecognized legacy rows.
            var retained = new HashSet<string>(StringComparer.Ordinal);
            var changed = false;
            foreach (var claim in current)
            {
                if (!PermissionGrantRules.IsValidStoredGrant(claim.ClaimType, claim.ClaimValue))
                    continue;
                var key = claim.ClaimValue!;
                if (module is not null &&
                    !string.Equals(PermissionCatalog.Find(key)!.Module, module, StringComparison.Ordinal))
                    continue;
                if (requested.Contains(key) && retained.Add(key))
                    continue;
                db.RoleClaims.Remove(claim);
                changed = true;
            }
            foreach (var key in requested.Except(retained, StringComparer.Ordinal))
            {
                db.RoleClaims.Add(new IdentityRoleClaim<string>
                {
                    RoleId = role.Id, ClaimType = PermissionCatalog.Find(key)!.ClaimType, ClaimValue = key
                });
                changed = true;
            }

            if (!changed)
            {
                await tx.CommitAsync(ct);
                return before;
            }

            // Advance the role stamp even on transitions to an empty grant set, avoiding an ABA revision.
            // Claims and stamp commit together, including through the legacy meeting endpoint.
            var nextStamp = Guid.NewGuid().ToString();
            var updated = await db.Roles.Where(r => r.Id == role.Id && r.CompanyId == role.CompanyId &&
                    r.ConcurrencyStamp == role.ConcurrencyStamp)
                .ExecuteUpdateAsync(s => s.SetProperty(r => r.ConcurrencyStamp, nextStamp), ct);
            if (updated != 1)
                throw new RequestFailureException(409, "Role permissions changed; refresh and retry.");
            role.ConcurrencyStamp = nextStamp;

            await db.SaveChangesAsync(ct);
            var after = CreateSnapshot(role, await ReadClaimsAsync(role.Id, ct));
            AuthorizationAudit.StageDelta(db, role.CompanyId, actor.EmployeeId,
                "Authorization.RolePermissionsChanged", "Role", role.Id,
                before.Permissions, after.Permissions, module);
            await notifications.RolePermissionsChangedAsync(role.CompanyId, role.Id, nextStamp, ct);
            await db.SaveChangesAsync(ct);
            await tx.CommitAsync(ct);
            return after;
        }
        catch (DbUpdateConcurrencyException)
        {
            throw new RequestFailureException(409, "Role permissions changed; refresh and retry.");
        }
        catch (DbUpdateException ex) when (ex.GetBaseException() is SqlException { Number: 1205 or 2601 or 2627 })
        {
            throw new RequestFailureException(409, "Concurrent permission change; refresh and retry.");
        }
        catch (SqlException ex) when (ex.Number == 1205)
        {
            throw new RequestFailureException(409, "Concurrent permission change; refresh and retry.");
        }
    }

    private async Task<Role> RequireRoleAsync(string roleId, CancellationToken ct)
    {
        var companyId = tenant.CompanyId;
        await access.RequirePermissionAsync(companyId, actor.EmployeeId, PermissionKeys.Roles.ManagePermissions, ct);

        var role = await db.Roles.AsNoTracking()
            .SingleOrDefaultAsync(r => r.CompanyId == companyId && r.Id == roleId, ct);
        if (role is null || !string.Equals(role.Id, roleId, StringComparison.Ordinal))
            throw new RequestFailureException(404, "Role not found in this company.");
        return role;
    }

    private Task<List<StoredPermissionClaim>> ReadClaimsAsync(string roleId, CancellationToken ct) =>
        db.RoleClaims.AsNoTracking()
            .Where(c => c.RoleId == roleId &&
                (c.ClaimType == PermissionCatalog.ClaimType || c.ClaimType == MeetingPermission.ClaimType))
            .Select(c => new StoredPermissionClaim(c.Id, c.ClaimType, c.ClaimValue))
            .ToListAsync(ct);

    private static RolePermissionSnapshot CreateSnapshot(Role role, IEnumerable<StoredPermissionClaim> claims)
    {
        // Filter claim types ordinally after SQL evaluation to avoid case-insensitive collation granting access.
        var stored = claims.Where(c =>
                string.Equals(c.Type, PermissionCatalog.ClaimType, StringComparison.Ordinal) ||
                string.Equals(c.Type, MeetingPermission.ClaimType, StringComparison.Ordinal))
            .OrderBy(c => c.Id).ToArray();
        var permissions = stored.Where(c => PermissionGrantRules.IsValidStoredGrant(c.Type, c.Value))
            .Select(c => c.Value!).Distinct(StringComparer.Ordinal)
            .OrderBy(x => x, StringComparer.Ordinal).ToArray();

        // Opaque revision includes all managed claim rows, including invalid legacy grants and duplicates.
        // Including row IDs detects legacy delete/reinsert edits even when grant values are unchanged.
        var revision = Convert.ToHexString(SHA256.HashData(JsonSerializer.SerializeToUtf8Bytes(new
        {
            role.CompanyId, role.Id, role.ConcurrencyStamp, Claims = stored
        })));
        return new RolePermissionSnapshot(role.Id, role.Name, permissions, revision);
    }

    private sealed record StoredPermissionClaim(int Id, string? Type, string? Value);
}
