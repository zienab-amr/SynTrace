using SynTrace.Application.Contracts.Meetings;

namespace SynTrace.Application.Contracts.Authorization;

// Templates are proposals, not authorization rules. The effective resolver only
// recognizes persisted claims (and independently verified reserved admin grants).
public static class DefaultRolePermissions
{
    private static readonly IReadOnlyList<string> AdministratorDefaults =
        Array.AsReadOnly(PermissionCatalog.All.Where(p => !p.RequiresCompanyAdmin)
            .Select(p => p.Key).OrderBy(p => p, StringComparer.Ordinal).ToArray());

    // Only a freshly created company's first administrator is seeded automatically.
    public static IReadOnlyList<string> NewCompanyAdministrator => AdministratorDefaults;

    // Existing tenants may deliberately have no grants. Never infer a denial's
    // absence from an empty claim set or restore a removed grant on startup.
    // These suggestions require explicit, revision-checked administrator approval.
    public static IReadOnlyList<string> SuggestForExistingRole(string? roleName)
    {
        if (string.Equals(roleName, "Admin", StringComparison.OrdinalIgnoreCase))
            return Array.AsReadOnly(AdministratorDefaults.Where(key =>
                PermissionCatalog.Find(key)!.ClaimType != MeetingPermission.ClaimType).ToArray());

        if (roleName is null || !StandardEmployeeRoles.Contains(roleName))
            return Array.Empty<string>();

        return EmployeeReadDefaults;
    }

    private static readonly HashSet<string> StandardEmployeeRoles = new(StringComparer.OrdinalIgnoreCase)
    {
        "Product Owner", "Project Manager", "Tech Lead", "Developer",
        "QA Engineer", "UI/UX Designer", "Tester"
    };

    // Conservative common starting point; role-specific write, source and meeting
    // authority remains an explicit company decision, not inferred from a title.
    private static readonly IReadOnlyList<string> EmployeeReadDefaults = Array.AsReadOnly(new[]
    {
        PermissionKeys.Projects.Read,
        PermissionKeys.Assistant.Use,
        PermissionKeys.Assistant.ReadHistory
    });
}
