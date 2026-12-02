namespace SynTrace.Application.Contracts.Authorization;

public sealed record RolePermissionSnapshot(
    string RoleId, string? RoleName, IReadOnlyList<string> Permissions, string Revision);

public interface IRolePermissionService
{
    Task<RolePermissionSnapshot> GetForRoleAsync(string roleId, CancellationToken ct);
    Task<RolePermissionSnapshot> ReplaceForRoleAsync(string roleId, string mode, string? module,
        IReadOnlyList<string> permissions, string revision, CancellationToken ct);
    Task<RolePermissionSnapshot> ReplaceMeetingPermissionsAsync(string roleId,
        IReadOnlyList<string> permissions, string? revision, CancellationToken ct);
}
