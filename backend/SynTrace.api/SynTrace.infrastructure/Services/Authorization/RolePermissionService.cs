using System.Data;
using System.Security.Cryptography;
using System.Text.Json;
using Microsoft.EntityFrameworkCore;
using SynTrace.Application.Contracts;
using SynTrace.Application.Contracts.Authorization;
using SynTrace.Application.Contracts.Meetings;
using SynTrace.Application.Exceptions;
using SynTrace.Domain.Entities;
using SynTrace.Infrastructure.Integrations.GitHub;
using SynTrace.Infrastructure.Persistence.Context;

namespace SynTrace.Infrastructure.Services.Authorization;

public sealed class RolePermissionService(
    SynTraceDbContext db, ICurrentTenant tenant, ICurrentEmployee actor,
    ProjectIntegrationAccess access) : IRolePermissionService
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

    private async Task<Role> RequireRoleAsync(string roleId, CancellationToken ct)
    {
        var companyId = tenant.CompanyId;
        if (!await access.IsCompanyAdminAsync(companyId, actor.EmployeeId, ct))
            throw new RequestFailureException(403, "A current company administrator is required.");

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
