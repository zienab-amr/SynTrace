using System.Collections.Frozen;

namespace SynTrace.Application.Contracts.Authorization;

// These rules evaluate grants already loaded for the current authenticated employee and company.
// They do not authenticate requests or establish tenant, project, or resource ownership.
public static class PermissionGrantRules
{
    public static bool IsAssignable(string? key) =>
        PermissionCatalog.Find(key) is { RequiresCompanyAdmin: false };

    public static bool IsValidStoredGrant(string? claimType, string? key) =>
        PermissionCatalog.Find(key) is { RequiresCompanyAdmin: false } definition
        && string.Equals(definition.ClaimType, claimType, StringComparison.Ordinal);

    // Reserved operations require independently verified current company-admin authority.
    // Non-reserved operations (including meeting actions) require an explicit role grant,
    // even for an administrator. The rollout must preserve existing legitimate grants.
    public static IReadOnlySet<string> ResolveEffectiveGrants(
        bool isCurrentCompanyAdmin,
        IEnumerable<(string? ClaimType, string? Key)> roleClaims)
    {
        ArgumentNullException.ThrowIfNull(roleClaims);
        var grants = new HashSet<string>(StringComparer.Ordinal);

        foreach (var (claimType, key) in roleClaims)
        {
            if (IsValidStoredGrant(claimType, key))
                grants.Add(key!);
        }

        if (isCurrentCompanyAdmin)
        {
            foreach (var definition in PermissionCatalog.All)
            {
                if (definition.RequiresCompanyAdmin)
                    grants.Add(definition.Key);
            }
        }

        return grants.ToFrozenSet(StringComparer.Ordinal);
    }

    // Only user-permission policies use this evaluator. Public auth endpoints, signed webhooks,
    // OAuth callbacks and internal service-key endpoints keep their own authentication rules.
    public static bool Allows(
        string? key, bool isCurrentCompanyAdmin, IReadOnlySet<string> effectiveGrants)
    {
        ArgumentNullException.ThrowIfNull(effectiveGrants);
        var definition = PermissionCatalog.Find(key);
        if (definition is null)
            return false;

        return definition.RequiresCompanyAdmin
            ? isCurrentCompanyAdmin
            : effectiveGrants.Contains(definition.Key);
    }
}
