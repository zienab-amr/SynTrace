using SynTrace.Application.Contracts.Authorization;
using SynTrace.Application.Contracts.Meetings;
using SynTrace.Application.Exceptions;

namespace SynTrace.Infrastructure.Services.Meetings;

public sealed class MeetingPermissionService(
    IEffectivePermissionService effectivePermissions, IRolePermissionService rolePermissions) : IMeetingPermissionService
{
    // This adapter is for the authenticated employee's HTTP request only. The saved
    // knowledge-source API, meeting gateway and assistant share the same SQL-backed
    // effective grant snapshot, including multi-role union and exact claim validation.
    public async Task<IReadOnlySet<string>> GetForEmployeeAsync(
        string companyId, string employeeId, CancellationToken ct)
    {
        var snapshot = await effectivePermissions.ResolveCurrentAsync(ct);
        if (snapshot is null ||
            !string.Equals(snapshot.CompanyId, companyId, StringComparison.Ordinal) ||
            !string.Equals(snapshot.EmployeeId, employeeId, StringComparison.Ordinal))
            throw new RequestFailureException(403, "Meeting access requires the current employee.");

        return MeetingPermission.All.Where(snapshot.Allows).ToHashSet(StringComparer.Ordinal);
    }

    public async Task<IReadOnlyList<string>> GetForRoleAsync(string roleId, CancellationToken ct) =>
        MeetingKeys(await rolePermissions.GetForRoleAsync(roleId, ct));

    public async Task<IReadOnlyList<string>> ReplaceForRoleAsync(
        string roleId, IReadOnlyList<string> permissions, CancellationToken ct) =>
        MeetingKeys(await rolePermissions.ReplaceMeetingPermissionsAsync(roleId, permissions, null, ct));

    private static string[] MeetingKeys(RolePermissionSnapshot snapshot) =>
        snapshot.Permissions.Where(p => MeetingPermission.All.Contains(p, StringComparer.Ordinal)).ToArray();
}
