using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.Options;
using SynTrace.Application.Contracts.Assistant;
using SynTrace.Application.Contracts.Authorization;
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
    IEffectivePermissionService effectivePermissions,
    IEmployeeIdentityLookupRepository identities) : IAssistantAccessContextProvider
{
    public async Task<AssistantAccessContext> GetForCurrentEmployeeAsync(
        string companyId, string employeeId, CancellationToken ct)
    {
        var snapshot = await effectivePermissions.ResolveCurrentAsync(ct);
        if (snapshot is null ||
            !string.Equals(snapshot.CompanyId, companyId, StringComparison.Ordinal) ||
            !string.Equals(snapshot.EmployeeId, employeeId, StringComparison.Ordinal) ||
            !snapshot.Allows(PermissionKeys.Assistant.Use) ||
            !snapshot.Allows(PermissionKeys.Projects.Read))
            return new AssistantAccessContext(new([], []), null, false);

        var resourceScope = await projectAccess.GetScopeAsync(companyId, employeeId, ct);
        var canReadJira = snapshot.Allows(PermissionKeys.Jira.Read);
        // The current AI knowledge search does not distinguish Documentation,
        // Requirements and MeetingNotes. Only forward its shared project scope
        // when every indexed knowledge kind is authorized. BE-09 introduces
        // independent source grants; this is deliberately fail-closed until then.
        var canReadAllKnowledge = snapshot.Allows(PermissionKeys.Documentation.ReadApproved) &&
            snapshot.Allows(PermissionKeys.Requirements.ReadApproved) &&
            snapshot.Allows(MeetingPermission.ReadApproved);
        // GitHub activity and code also share a single legacy binding scope.
        var canReadGitHub = canReadAllKnowledge &&
            snapshot.Allows(PermissionKeys.GitHub.ReadActivity) &&
            snapshot.Allows(PermissionKeys.GitHub.ReadCode);

        var jiraKeys = canReadJira ? resourceScope.JiraKeys : Array.Empty<string>();
        var sharedProjects = canReadAllKnowledge ? resourceScope.SynTraceProjectIds : Array.Empty<string>();
        var grants = MeetingPermission.All.Where(snapshot.Allows).ToHashSet(StringComparer.Ordinal);
        var meetingScope = jiraKeys.Concat(grants.Contains(MeetingPermission.ReadApproved)
            ? resourceScope.SynTraceProjectIds : Array.Empty<string>())
            .Distinct(StringComparer.OrdinalIgnoreCase).ToArray();
        var scope = new AssistantProjectScope(jiraKeys, sharedProjects)
        {
            AuthorizedMeetingProjectIds = meetingScope,
            MeetingPermissions = options.Value.EnableMeetingContract ? MeetingAssistantPermissions.From(grants) : null
        };
        var canAsk = jiraKeys.Count > 0 ||
            ((options.Value.EnableSynTraceProjectScope || options.Value.EnableMeetingContract) && sharedProjects.Count > 0) ||
            (options.Value.EnableMeetingContract && meetingScope.Length > 0);
        if (!canAsk) return new AssistantAccessContext(new([], []), null, false);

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

        var jiraAccountId = canReadJira ? identity.JiraAccountId : null;
        var githubBindings = !canReadGitHub ? Array.Empty<string>() : await (from binding in db.Set<GitHubRepositoryBinding>().AsNoTracking()
            join connection in db.Set<GitHubConnection>().AsNoTracking() on binding.CompanyId equals connection.CompanyId
            join state in db.Set<GitHubRepositorySync>().AsNoTracking() on binding.Id equals state.BindingId
            where binding.CompanyId == companyId && scope.SynTraceProjectIds.Contains(binding.ProjectId) &&
                binding.IsActive && connection.InstallationId == binding.InstallationId &&
                connection.IsActive && !connection.IsSuspended && !state.Revoked
            orderby binding.Id
            select binding.Id).ToArrayAsync(ct);
        scope = scope with { GitHubUserId = canReadGitHub ? identity.GitHubUserId : null,
            GitHubLogin = canReadGitHub ? identity.GitHubLogin : null,
            AllowedGitHubBindingIds = githubBindings };

        if (!options.Value.EnableMeetingContract)
            return new AssistantAccessContext(scope, jiraAccountId, true);

        return new AssistantAccessContext(scope, jiraAccountId, true)
        {
            HistoryCount = Math.Clamp(options.Value.MeetingHistoryCount, 1, 30)
        };
    }
}
