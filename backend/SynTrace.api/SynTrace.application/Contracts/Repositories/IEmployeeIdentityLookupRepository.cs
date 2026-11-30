using SynTrace.Application.DTOs.Responses;

namespace SynTrace.Application.Contracts.Repositories;

/// <summary>Tenant-scoped, read-only resolution for authenticated users and the internal AI service.</summary>
public interface IEmployeeIdentityLookupRepository
{
    Task<EmployeeIdentityResolution?> GetEmployeeIdentityAsync(
        string companyId, string employeeId, CancellationToken cancellationToken);

    Task<IReadOnlyList<InternalEmployeeIdentityDTO>> GetCompanyIdentitiesAsync(
        string companyId,
        CancellationToken cancellationToken);
}

/// <summary>Verified personal links only; organization grants never establish personal identity.</summary>
public sealed record EmployeeIdentityResolution(
    string EmployeeId, string? JiraAccountId, string? JiraCloudId,
    bool JiraIdentityAmbiguous, long? GitHubUserId, string? GitHubLogin);
