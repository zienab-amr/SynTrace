namespace SynTrace.Application.Contracts.Authorization;

public sealed record EffectiveEmployeeRole(string Id, string Name);

public sealed record EffectivePermissionSnapshot(
    string CompanyId,
    string EmployeeId,
    bool IsCompanyAdmin,
    IReadOnlyList<EffectiveEmployeeRole> Roles,
    IReadOnlySet<string> Permissions)
{
    public bool IsCompanyManager => IsCompanyAdmin;

    public bool Allows(string? permission) =>
        PermissionGrantRules.Allows(permission, IsCompanyAdmin, Permissions);
}

public interface IEffectivePermissionService
{
    // Null means there is no authenticated, existing employee in the current company.
    // An existing employee with no assigned roles has an empty permission set instead.
    Task<EffectivePermissionSnapshot?> ResolveCurrentAsync(CancellationToken ct);
}
