using System.Security.Cryptography;
using System.Text.Json;
using SynTrace.Application.Contracts.Authorization;

namespace SynTrace.Application.DTOs.Responses;

public sealed record CurrentPermissionsResponseDTO(
    string CompanyId,
    string EmployeeId,
    bool IsCompanyAdmin,
    IReadOnlyList<EffectiveEmployeeRole> Roles,
    IReadOnlyList<string> Permissions,
    string Revision)
{
    // Preferred name for new clients. Preserve the old wire field and revision
    // algorithm for clients already deployed; neither is an authorization grant.
    public bool IsCompanyManager => IsCompanyAdmin;

    public static CurrentPermissionsResponseDTO From(EffectivePermissionSnapshot snapshot)
    {
        var roles = snapshot.Roles.OrderBy(r => r.Id, StringComparer.Ordinal)
            .ThenBy(r => r.Name, StringComparer.Ordinal).ToArray();
        var permissions = snapshot.Permissions.OrderBy(p => p, StringComparer.Ordinal).ToArray();

        // A content revision for the authenticated user's effective authorization state.
        // It is not a session token or a monotonic revocation epoch.
        var revision = Convert.ToHexString(SHA256.HashData(JsonSerializer.SerializeToUtf8Bytes(new
        {
            Version = 1,
            snapshot.CompanyId,
            snapshot.EmployeeId,
            snapshot.IsCompanyAdmin,
            Roles = roles,
            Permissions = permissions
        })));

        return new CurrentPermissionsResponseDTO(
            snapshot.CompanyId, snapshot.EmployeeId, snapshot.IsCompanyAdmin,
            Array.AsReadOnly(roles), Array.AsReadOnly(permissions), revision);
    }
}
