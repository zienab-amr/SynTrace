namespace SynTrace.Application.Contracts.Authorization;

public sealed record RolePermissionSnapshot(
    string RoleId, string? RoleName, IReadOnlyList<string> Permissions, string Revision);

public interface IRolePermissionService
{
    Task<RolePermissionSnapshot> GetForRoleAsync(string roleId, CancellationToken ct);
}
