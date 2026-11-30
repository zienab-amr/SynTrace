using Microsoft.EntityFrameworkCore;
using SynTrace.Application.Contracts.Repositories;
using SynTrace.Application.DTOs.Responses;
using SynTrace.Domain.Entities.GitHub;
using SynTrace.Domain.Enums;
using SynTrace.Infrastructure.Persistence.Context;

namespace SynTrace.Infrastructure.Repositories;

/// <summary>Single source of truth for personal identities. All lookups are explicitly tenant-scoped,
/// including internal requests that have no employee JWT.</summary>
public sealed class EmployeeIdentityLookupRepository(SynTraceDbContext db)
    : IEmployeeIdentityLookupRepository
{
    public async Task<EmployeeIdentityResolution?> GetEmployeeIdentityAsync(
        string companyId, string employeeId, CancellationToken cancellationToken)
        => (await ResolveAsync(companyId, employeeId, cancellationToken)).SingleOrDefault();

    public async Task<IReadOnlyList<InternalEmployeeIdentityDTO>> GetCompanyIdentitiesAsync(
        string companyId, CancellationToken cancellationToken)
        => (await ResolveAsync(companyId, null, cancellationToken))
            .Select(x => new InternalEmployeeIdentityDTO(x.EmployeeId, x.JiraAccountId, x.GitHubUserId, x.GitHubLogin))
            .ToArray();

    private async Task<IReadOnlyList<EmployeeIdentityResolution>> ResolveAsync(
        string companyId, string? employeeId, CancellationToken ct)
    {
        var employees = db.Employees.AsNoTracking().Where(e => e.CompanyId == companyId);
        var requested = employees.Where(e => employeeId == null || e.Id == employeeId);
        var employeeIds = await requested.OrderBy(e => e.Id).Select(e => e.Id).ToListAsync(ct);
        if (employeeIds.Count == 0)
            return Array.Empty<EmployeeIdentityResolution>();

        var githubLinks = await db.Set<GitHubEmployeeIdentity>().AsNoTracking()
            .Where(g => g.CompanyId == companyId && (employeeId == null || g.EmployeeId == employeeId) &&
                g.GitHubUserId > 0 && employees.Any(e => e.Id == g.EmployeeId))
            .Select(g => new { g.EmployeeId, g.GitHubUserId, g.GitHubLogin })
            .ToListAsync(ct);
        // The database also enforces unique GitHub account ownership within a tenant.
        var githubByEmployee = githubLinks.ToDictionary(g => g.EmployeeId, StringComparer.Ordinal);

        var activeCloudId = await db.JiraConnections.AsNoTracking()
            .Where(c => c.CompanyId == companyId && c.JiraConnectionType == JiraConnectionType.Company && c.status)
            .Select(c => c.CloudId).SingleOrDefaultAsync(ct);

        // Load only identity metadata, never encrypted tokens. The duplicate check must consider
        // every employee on this site, even when resolving only the current employee.
        var jiraLinks = string.IsNullOrWhiteSpace(activeCloudId)
            ? new List<JiraEmployeeLink>()
            : await db.JiraConnections.AsNoTracking()
                .Where(c => c.CompanyId == companyId && c.JiraConnectionType == JiraConnectionType.Employee &&
                    c.status && c.CloudId == activeCloudId && employees.Any(e => e.Id == c.ConnectedByEmployeeId))
                .Select(c => new JiraEmployeeLink(c.ConnectedByEmployeeId, c.JiraAccountId))
                .ToListAsync(ct);

        var ambiguousAccountIds = jiraLinks
            .Where(j => !string.IsNullOrWhiteSpace(j.AccountId))
            .GroupBy(j => j.AccountId, StringComparer.Ordinal)
            .Where(g => g.Select(j => j.EmployeeId).Distinct(StringComparer.Ordinal).Count() > 1)
            .Select(g => g.Key).ToHashSet(StringComparer.Ordinal);
        var jiraByEmployee = jiraLinks.ToLookup(j => j.EmployeeId, StringComparer.Ordinal);

        return employeeIds.Select(id =>
        {
            githubByEmployee.TryGetValue(id, out var github);
            var candidates = jiraByEmployee[id].ToArray();
            var jira = candidates.Length == 1 ? candidates[0] : null;
            var ambiguous = candidates.Length > 1 || (jira is not null &&
                (string.IsNullOrWhiteSpace(jira.AccountId) || ambiguousAccountIds.Contains(jira.AccountId)));
            var validJira = jira is not null && !ambiguous;
            return new EmployeeIdentityResolution(id,
                validJira ? jira!.AccountId : null, validJira ? activeCloudId : null, ambiguous,
                github?.GitHubUserId, string.IsNullOrWhiteSpace(github?.GitHubLogin) ? null : github.GitHubLogin);
        }).ToArray();
    }

    private sealed record JiraEmployeeLink(string EmployeeId, string AccountId);
}
