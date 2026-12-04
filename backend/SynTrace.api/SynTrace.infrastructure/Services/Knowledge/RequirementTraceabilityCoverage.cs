using System.Data;
using Microsoft.EntityFrameworkCore;
using SynTrace.Application.Contracts.Authorization;
using SynTrace.Application.DTOs.Responses;
using SynTrace.Domain.Entities.GitHub;
using SynTrace.Domain.Entities.Knowledge;
using SynTrace.Domain.Enums;
using SynTrace.Domain.Enums.Jira;

namespace SynTrace.Infrastructure.Services.Knowledge;

public sealed partial class RequirementTraceabilityReadService
{
    // The same requirement and permission snapshot is used for every dimension.
    // No remote calls and no nested transactions. Status is descriptive, not a
    // delivery verdict or a percentage of all business acceptance criteria.
    public async Task<RequirementCoverageDTO> ReadCoverageAsync(string projectId,
        Guid requirementId, CancellationToken ct)
    {
        await using var tx = await db.Database.BeginTransactionAsync(IsolationLevel.Serializable, ct);
        var s = await ReadTestScopeAsync(projectId, requirementId, false, ct);
        var jira = await ReadJiraCoverageAsync(s, ct);
        var github = await ReadGitHubCoverageAsync(s, ct);
        var testing = await ReadTestingCoverageAsync(s, ct);
        var result = new RequirementCoverageDTO(requirementId, s.Requirement.EvidenceId,
            s.Requirement.SourceVersion, DateTime.UtcNow, jira, github, testing);
        await tx.CommitAsync(ct);
        return result;
    }

    private async Task<(string State, JiraLinkScope? Scope)> ResolveCoverageJiraAsync(TestScope s, CancellationToken ct)
    {
        if (!s.Scope.ReadJira) return ("restricted", null);
        if (s.Scope.JiraProjectId is null) return ("notMapped", null);
        var connection = await db.JiraConnections.AsNoTracking().Where(c =>
            c.CompanyId == s.Scope.CompanyId && c.status && c.JiraConnectionType == JiraConnectionType.Company)
            .Select(c => new { c.Id, c.LastSyncedAt, c.SyncStatus }).SingleOrDefaultAsync(ct);
        if (connection is null) return ("notConnected", null);
        if (connection.LastSyncedAt is null) return ("notSynchronized", null);
        var project = await db.JiraProjects.IgnoreQueryFilters().AsNoTracking()
            .Where(j => j.CompanyId == s.Scope.CompanyId && j.Id == s.Scope.JiraProjectId)
            .Select(j => j.ExternalId).SingleOrDefaultAsync(ct);
        if (project is null) return ("notMapped", null);
        return (connection.SyncStatus == JiraSyncStatus.Completed ? "available" : "partial",
            new JiraLinkScope(s.Scope, s.Requirement, connection.Id, project));
    }

    private async Task<RequirementJiraCoverageDTO> ReadJiraCoverageAsync(TestScope s, CancellationToken ct)
    {
        var (state, scope) = await ResolveCoverageJiraAsync(s, ct);
        if (scope is null) return new(state);
        var issues = Issues(scope);
        var linked = from l in Links(scope).AsNoTracking()
                     join i in issues on new { Id = l.JiraIssueId, ExternalId = l.IssueExternalId }
                         equals new { i.Id, i.ExternalId }
                     select new { l.EvidenceId, i.Id, i.IssueType, i.StatusCategory };
        var defects = from l in DefectLinks(scope).AsNoTracking()
                      join i in DefectIssues(scope) on new { Id = l.JiraIssueId, ExternalId = l.IssueExternalId }
                          equals new { i.Id, i.ExternalId }
                      select new { l.EvidenceId, i.Id, i.IssueType, i.StatusCategory };

        // One issue can be linked as a normal Jira item, a defect, and through
        // multiple failed executions. Union by canonical issue identity first.
        var active = linked.Where(x => x.EvidenceId == s.Requirement.EvidenceId)
            .Select(x => new { x.Id, x.IssueType, x.StatusCategory })
            .Union(defects.Where(x => x.EvidenceId == s.Requirement.EvidenceId)
                .Select(x => new { x.Id, x.IssueType, x.StatusCategory }));
        var groups = await active.GroupBy(x => new
            {
                Kind = x.IssueType == null || x.IssueType == "" ? "unknown" :
                    x.IssueType.ToLower() == "bug" ? "defect" : "work",
                x.StatusCategory
            })
            .Select(g => new { g.Key.Kind, g.Key.StatusCategory, Count = g.Count() }).ToListAsync(ct);
        var work = groups.Where(x => x.Kind == "work").ToArray();
        var bugs = groups.Where(x => x.Kind == "defect").ToArray();
        // This metric deliberately counts link records, not distinct issues.
        var stale = await linked.CountAsync(x => x.EvidenceId != s.Requirement.EvidenceId, ct)
            + await defects.CountAsync(x => x.EvidenceId != s.Requirement.EvidenceId, ct);
        return new(state,
            work.Sum(x => x.Count),
            work.Where(x => x.StatusCategory == "done").Sum(x => x.Count),
            work.Where(x => x.StatusCategory is "new" or "indeterminate").Sum(x => x.Count),
            work.Where(x => x.StatusCategory is not ("new" or "indeterminate" or "done")).Sum(x => x.Count),
            groups.Where(x => x.Kind == "unknown").Sum(x => x.Count),
            bugs.Sum(x => x.Count),
            bugs.Where(x => x.StatusCategory is "new" or "indeterminate").Sum(x => x.Count),
            bugs.Where(x => x.StatusCategory == "done").Sum(x => x.Count),
            bugs.Where(x => x.StatusCategory is not ("new" or "indeterminate" or "done")).Sum(x => x.Count),
            stale);
    }

    private async Task<(string State, GitHubLinkScope Scope)> ResolveCoverageGitHubAsync(TestScope s, CancellationToken ct)
    {
        var grants = await permissions.LoadAsync(s.Scope.CompanyId, employee.EmployeeId, ct);
        var activity = grants?.Allows(PermissionKeys.GitHub.ReadActivity) == true;
        var code = grants?.Allows(PermissionKeys.GitHub.ReadCode) == true;
        var scope = new GitHubLinkScope(s.Scope, s.Requirement, activity, code);
        if (!activity && !code) return ("restricted", scope);
        var states = await (from b in db.Set<GitHubRepositoryBinding>().AsNoTracking()
                            join c in db.Set<GitHubConnection>().AsNoTracking() on b.CompanyId equals c.CompanyId
                            join sync in db.Set<GitHubRepositorySync>().AsNoTracking() on b.Id equals sync.BindingId
                            where b.CompanyId == s.Scope.CompanyId && b.ProjectId == s.Scope.ProjectId &&
                                b.IsActive && c.IsActive && !c.IsSuspended && c.InstallationId == b.InstallationId &&
                                !sync.Revoked
                            select new { sync.LastSuccessAtUtc, sync.CompletedVersion, sync.RequestedVersion, sync.LastFailure })
            .ToListAsync(ct);
        if (states.Count == 0) return ("unavailable", scope);
        if (states.All(x => x.LastSuccessAtUtc is null)) return ("notSynchronized", scope);
        var state = states.Any(x => x.LastSuccessAtUtc is null || x.CompletedVersion < x.RequestedVersion ||
            x.LastFailure != null) ? "partial" : "available";
        return (state, scope);
    }

    private async Task<RequirementGitHubCoverageDTO> ReadGitHubCoverageAsync(TestScope s, CancellationToken ct)
    {
        var (state, scope) = await ResolveCoverageGitHubAsync(s, ct);
        var activity = scope.ReadActivity;
        var code = scope.ReadCode;
        if (state is not ("available" or "partial")) return new(state, activity, code);
        var linked = from l in GitHubLinks(scope).AsNoTracking()
                     join g in GitHubItems(scope) on new { l.BindingId, l.RepositoryId, l.Kind, l.EntityId }
                         equals new { BindingId = g.Binding.Id, g.Binding.RepositoryId, g.Item.Kind, g.Item.EntityId }
                     select new { l.EvidenceId, l.GitHubSourceVersion, l.BindingId, l.Kind, l.EntityId,
                         CurrentVersion = g.Item.SourceVersion };
        var current = linked.Where(x => x.EvidenceId == s.Requirement.EvidenceId &&
                x.GitHubSourceVersion == x.CurrentVersion)
            .Select(x => new { x.BindingId, x.Kind, x.EntityId }).Distinct();
        var groups = await current.GroupBy(x => x.Kind)
            .Select(g => new { Kind = g.Key, Count = g.Count() }).ToDictionaryAsync(x => x.Kind, x => x.Count, ct);
        var stale = await linked.CountAsync(x => x.EvidenceId != s.Requirement.EvidenceId ||
            x.GitHubSourceVersion != x.CurrentVersion, ct);
        return new(state, activity, code, activity ? groups.GetValueOrDefault("commit") : null,
            activity ? groups.GetValueOrDefault("pull_request") : null,
            code ? groups.GetValueOrDefault("file") : null, stale);
    }

    private async Task<RequirementTestingCoverageDTO> ReadTestingCoverageAsync(TestScope s, CancellationToken ct)
    {
        var cases = TestCases(s).AsNoTracking();
        var counts = await cases.GroupBy(x => x.EvidenceId == s.Requirement.EvidenceId)
            .Select(g => new { Current = g.Key, Count = g.Count() })
            .ToDictionaryAsync(x => x.Current, x => x.Count, ct);
        var total = counts.GetValueOrDefault(true);
        var old = counts.GetValueOrDefault(false);
        var current = cases.Where(x => x.EvidenceId == s.Requirement.EvidenceId);
        var latest = from execution in db.Set<RequirementTestExecution>().AsNoTracking()
                     join test in current on execution.TestCaseId equals test.Id
                     where !db.Set<RequirementTestExecution>().Any(x => x.TestCaseId == execution.TestCaseId &&
                         x.Sequence > execution.Sequence)
                     select execution;
        var outcomes = await latest.GroupBy(x => x.Outcome)
            .Select(g => new { Outcome = g.Key, Count = g.Count() })
            .ToDictionaryAsync(x => x.Outcome, x => x.Count, ct);
        var executed = outcomes.Values.Sum();
        var passed = outcomes.GetValueOrDefault("passed");
        var failed = outcomes.GetValueOrDefault("failed");
        var blocked = outcomes.GetValueOrDefault("blocked");
        var unknown = executed - passed - failed - blocked;
        var notExecuted = total - executed;
        decimal? Percent(int n) => total == 0 ? null : Math.Round(100m * n / total, 2);
        var state = total == 0 ? (old > 0 ? "needsReview" : "noCases") :
            failed > 0 ? "reportedFailed" : blocked > 0 ? "blocked" :
            unknown > 0 ? "unknown" : notExecuted > 0 ? "incomplete" : "allReportedPassed";
        return new(total, old, executed, passed, failed, blocked, notExecuted, unknown,
            Percent(executed), Percent(passed), state);
    }
}
