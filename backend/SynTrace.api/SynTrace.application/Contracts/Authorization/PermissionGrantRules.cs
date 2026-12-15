using System.Collections.Frozen;

namespace SynTrace.Application.Contracts.Authorization;

// Only persisted, recognized grants confer authority. Role names are never business permissions.
public static class PermissionGrantRules
{
    public static bool IsAssignable(string? key) => PermissionCatalog.IsKnown(key);

    public static bool IsValidStoredGrant(string? claimType, string? key) =>
        PermissionCatalog.Find(key) is { } definition &&
        string.Equals(definition.ClaimType, claimType, StringComparison.Ordinal);

    // The bool is retained for source compatibility; the role name does not grant permissions.
    public static IReadOnlySet<string> ResolveEffectiveGrants(
        bool isCurrentCompanyAdmin, IEnumerable<(string? ClaimType, string? Key)> roleClaims)
    {
        ArgumentNullException.ThrowIfNull(roleClaims);
        return roleClaims.Where(c => IsValidStoredGrant(c.ClaimType, c.Key))
            .Select(c => c.Key!).ToFrozenSet(StringComparer.Ordinal);
    }

    public static bool Allows(string? key, bool isCurrentCompanyAdmin, IReadOnlySet<string> effectiveGrants) =>
        PermissionCatalog.IsKnown(key) && effectiveGrants.Contains(key!);

    // Delegation is an explicit high-trust permission, not an implicit role-name bypass.
    public static bool CanDelegate(EffectivePermissionSnapshot actor, IEnumerable<string> keys) =>
        actor.Allows(PermissionKeys.Roles.DelegateAll) || keys.All(actor.Allows);
}
