using System.Security.Cryptography;
using System.Text.Json;
using Microsoft.AspNetCore.DataProtection;
using SynTrace.Application.Contracts.Assistant;
using SynTrace.Application.Contracts.Authorization;
using SynTrace.Application.DTOs.Requests;

namespace SynTrace.Infrastructure.Services.Assistant;

// The AI may relay this opaque, short-lived capability but cannot mint one
// using its shared service API key. Live SQL authorization is still mandatory.
public sealed class AssistantTraceabilityGrant(IDataProtectionProvider provider)
{
    private readonly ITimeLimitedDataProtector protector = provider
        .CreateProtector("SynTrace.Assistant.Traceability.Read.v1").ToTimeLimitedDataProtector();

    private sealed record Grant(string CompanyId, string EmployeeId, string AuthorizationRevision,
        string[] ProjectIds);

    public string? Issue(string companyId, string employeeId, AssistantFeatureAuthorization auth)
    {
        if (auth.ContractVersion != 1 || !auth.EffectivePermissions.Contains(PermissionKeys.Assistant.Use, StringComparer.Ordinal) ||
            !auth.EffectivePermissions.Contains(PermissionKeys.KnowledgeGraph.Read, StringComparer.Ordinal) ||
            !auth.EffectivePermissions.Contains(PermissionKeys.Requirements.ReadApproved, StringComparer.Ordinal))
            return null;
        var ids = auth.SourceScopes.RequirementsProjectIds.Distinct(StringComparer.Ordinal).ToArray();
        if (ids.Length == 0) return null;
        // Bound the capability size; do not silently widen project scope.
        if (ids.Length > 1000) return null;
        return protector.Protect(JsonSerializer.Serialize(new Grant(companyId, employeeId,
            auth.AuthorizationRevision, ids)), TimeSpan.FromMinutes(12));
    }

    public bool Allows(string token, AssistantTraceabilityReadRequest request)
    {
        if (string.IsNullOrWhiteSpace(token) || token.Length > 32768) return false;
        try
        {
            var grant = JsonSerializer.Deserialize<Grant>(protector.Unprotect(token));
            return grant is not null && grant.ProjectIds is not null &&
                string.Equals(grant.CompanyId, request.CompanyId, StringComparison.Ordinal) &&
                string.Equals(grant.EmployeeId, request.EmployeeId, StringComparison.Ordinal) &&
                string.Equals(grant.AuthorizationRevision, request.AuthorizationRevision, StringComparison.Ordinal) &&
                grant.ProjectIds.Contains(request.ProjectId, StringComparer.Ordinal);
        }
        catch (CryptographicException) { return false; }
        catch (JsonException) { return false; }
    }
}
