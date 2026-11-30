using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.Options;
using SynTrace.Application.Contracts.Assistant;
using SynTrace.Application.Contracts.Meetings;
using SynTrace.Application.Contracts.Repositories;
using SynTrace.Infrastructure.Options;
using SynTrace.Domain.Entities.GitHub;
using SynTrace.Infrastructure.Persistence.Context;

namespace SynTrace.Infrastructure.Services.Assistant;

/// <summary>Infrastructure adapter for the assistant access policy and personal provider identity lookup.</summary>
public sealed class AssistantAccessContextProvider(
    AssistantProjectAccess projectAccess,
    SynTraceDbContext db,
    IOptions<AiServiceOptions> options,
    IMeetingPermissionService meetingPermissions,
    IEmployeeIdentityLookupRepository identities) : IAssistantAccessContextProvider
{
    public async Task<AssistantAccessContext> GetForCurrentEmployeeAsync(
        string companyId, string employeeId, CancellationToken ct)
    {
        var scope = await projectAccess.GetScopeAsync(companyId, employeeId, ct);
        var canAsk = scope.JiraKeys.Count > 0 ||
            ((options.Value.EnableSynTraceProjectScope || options.Value.EnableMeetingContract) && scope.SynTraceProjectIds.Count > 0);
        if (!canAsk) return new AssistantAccessContext(scope, null, false);

        var employee = await db.Employees.AsNoTracking()
            .Where(e => e.Id == employeeId && e.CompanyId == companyId)
            .Select(e => new { e.FirstName, e.LastName })
            .SingleOrDefaultAsync(ct);
        if (employee is not null)
        {
            var name = string.Join(" ", new[] { employee.FirstName, employee.LastName }
                .Where(part => !string.IsNullOrWhiteSpace(part))).Trim();
            scope = scope with { EmployeeDisplayName = name.Length <= 300 ? name : name[..300] };
        }

        var identity = await identities.GetEmployeeIdentityAsync(companyId, employeeId, ct);
        if (identity is null)
            return new AssistantAccessContext(new([], []), null, false);

        var jiraAccountId = identity.JiraAccountId;
        var githubBindings = await (from binding in db.Set<GitHubRepositoryBinding>().AsNoTracking()
            join connection in db.Set<GitHubConnection>().AsNoTracking() on binding.CompanyId equals connection.CompanyId
            join state in db.Set<GitHubRepositorySync>().AsNoTracking() on binding.Id equals state.BindingId
            where binding.CompanyId == companyId && scope.SynTraceProjectIds.Contains(binding.ProjectId) &&
                binding.IsActive && connection.InstallationId == binding.InstallationId &&
                connection.IsActive && !connection.IsSuspended && !state.Revoked
            orderby binding.Id
            select binding.Id).ToArrayAsync(ct);
        scope = scope with { GitHubUserId = identity.GitHubUserId, GitHubLogin = identity.GitHubLogin,
            AllowedGitHubBindingIds = githubBindings };

        if (!options.Value.EnableMeetingContract)
            return new AssistantAccessContext(scope, jiraAccountId, true);

        var grants = await meetingPermissions.GetForEmployeeAsync(companyId, employeeId, ct);
        scope = scope with { MeetingPermissions = MeetingAssistantPermissions.From(grants) };
        return new AssistantAccessContext(scope, jiraAccountId, true)
        {
            HistoryCount = Math.Clamp(options.Value.MeetingHistoryCount, 1, 30)
        };
    }
}
