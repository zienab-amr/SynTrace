using System.Data;
using Microsoft.EntityFrameworkCore;
using SynTrace.Application.DTOs.Requests;
using SynTrace.Application.DTOs.Responses;
using SynTrace.Application.Exceptions;
using SynTrace.Domain.Entities.Knowledge;

namespace SynTrace.Infrastructure.Services.Knowledge;

public sealed partial class RequirementTraceabilityReadService
{
    // A bounded page of current approved requirements; aggregate each evidence
    // dimension independently in SQL to avoid Cartesian counts and N+1 reads.
    public async Task<RequirementMatrixPageDTO> ReadMatrixAsync(RequirementTraceabilityQuery filter, CancellationToken ct)
    {
        if (filter.Offset < 0 || filter.Offset > int.MaxValue - 100 || filter.Limit is < 1 or > 100 ||
            filter.Search is { Length: > 200 } ||
            filter.SourceKind is not (null or KnowledgeSourceKind.Requirements or KnowledgeSourceKind.MeetingNotes))
            throw new RequestFailureException(400, "Invalid matrix filters.");

        await using var tx = await db.Database.BeginTransactionAsync(IsolationLevel.Serializable, ct);
        var scope = await ReadScopeAsync(filter.ProjectId, filter.SourceKind, ct);
        var rows = Visible(scope);
        if (filter.SourceKind is { } kind) rows = rows.Where(r => r.SourceKind == kind);
        if (!string.IsNullOrWhiteSpace(filter.Search))
        {
            var term = filter.Search.Trim();
            rows = rows.Where(r => r.Requirement.Contains(term) || r.SourceTitle.Contains(term));
        }
        var total = await rows.CountAsync(ct);
        var page = await rows.OrderByDescending(r => r.ApprovedAtUtc).ThenBy(r => r.RequirementId)
            .Skip(filter.Offset).Take(filter.Limit).ToListAsync(ct);
        var now = DateTime.UtcNow;
        if (page.Count == 0)
        {
            await tx.CommitAsync(ct);
            return new(scope.ProjectId, [], filter.Offset, filter.Limit, total, null, now);
        }

        var ids = page.Select(r => r.EvidenceId).ToArray();
        var selected = Visible(scope).Where(r => ids.Contains(r.EvidenceId));
        var first = new TestScope(scope, page[0]);
        var (jiraState, jiraScope) = await ResolveCoverageJiraAsync(first, ct);
        var (githubState, githubScope) = await ResolveCoverageGitHubAsync(first, ct);

        var jira = await MatrixJiraAsync(scope, selected, jiraState, jiraScope, ct);
        var github = await MatrixGitHubAsync(scope, selected, githubState, githubScope, ct);
        var testing = await MatrixTestingAsync(scope, selected, ct);
        var decisions = new Dictionary<Guid, RequirementMatrixDecisionDTO>();
        var fullEvidence = scope.ReadJira && githubScope.ReadActivity && githubScope.ReadCode;
        if (fullEvidence)
        {
            var all = db.Set<RequirementDeliveryDecision>().AsNoTracking().Where(d =>
                d.CompanyId == scope.CompanyId && d.ProjectId == scope.ProjectId);
            var latest = await (from d in all
                join r in selected on new { d.SourceId, d.RequirementId } equals new { r.SourceId, r.RequirementId }
                where !all.Any(x => x.SourceId == d.SourceId && x.RequirementId == d.RequirementId &&
                    x.Sequence > d.Sequence)
                select new { CurrentId = r.EvidenceId, d.Id, d.Decision, d.EvidenceId,
                    d.SourceVersion, d.ReviewedAtUtc }).ToListAsync(ct);
            decisions = latest.ToDictionary(x => x.CurrentId, x => new RequirementMatrixDecisionDTO(
                x.Id, x.Decision, x.EvidenceId, x.SourceVersion, x.ReviewedAtUtc,
                x.EvidenceId == x.CurrentId));
        }
        var items = page.Select(r => new RequirementMatrixRowDTO(r.RequirementId, r.EvidenceId,
            r.SourceId, r.SourceVersion, r.SourceKind, r.SourceTitle, r.Requirement, r.ApprovedAtUtc,
            jira.GetValueOrDefault(r.EvidenceId) ?? EmptyMatrixJira(jiraState, jiraScope != null),
            github.GetValueOrDefault(r.EvidenceId) ?? EmptyMatrixGitHub(githubState, githubScope),
            testing.GetValueOrDefault(r.EvidenceId) ?? MatrixTestCoverage(0, 0, 0, 0, 0, 0),
            fullEvidence ? "notEvaluated" : "restricted",
            decisions.GetValueOrDefault(r.EvidenceId))).ToArray();
        await tx.CommitAsync(ct);
        return new(scope.ProjectId, items, filter.Offset, filter.Limit, total,
            TestNext(filter.Offset, items.Length, total), now);
    }

    private static RequirementJiraCoverageDTO EmptyMatrixJira(string state, bool available) =>
        available ? new(state, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0) : new(state);

    private async Task<Dictionary<Guid, RequirementJiraCoverageDTO>> MatrixJiraAsync(
        Scope scope, IQueryable<TraceableRequirementDTO> selected, string state, JiraLinkScope? linkScope,
        CancellationToken ct)
    {
        if (linkScope is null) return new();
        var issues = Issues(linkScope);
        var links = db.Set<RequirementJiraLink>().AsNoTracking().Where(l =>
            l.CompanyId == scope.CompanyId && l.ProjectId == scope.ProjectId && l.ConnectionId == linkScope.ConnectionId);
        var defects = db.Set<RequirementDefectLink>().AsNoTracking().Where(l =>
            l.CompanyId == scope.CompanyId && l.ProjectId == scope.ProjectId && l.ConnectionId == linkScope.ConnectionId);
        var linked = from l in links
            join r in selected on new { l.SourceId, l.RequirementId } equals new { r.SourceId, r.RequirementId }
            join i in issues on new { Id = l.JiraIssueId, ExternalId = l.IssueExternalId } equals new { i.Id, i.ExternalId }
            select new { CurrentId = r.EvidenceId, l.EvidenceId, i.Id, i.IssueType, i.StatusCategory };
        var bugLinks = from l in defects
            join r in selected on new { l.SourceId, l.RequirementId } equals new { r.SourceId, r.RequirementId }
            join i in DefectIssues(linkScope) on new { Id = l.JiraIssueId, ExternalId = l.IssueExternalId } equals new { i.Id, i.ExternalId }
            select new { CurrentId = r.EvidenceId, l.EvidenceId, i.Id, i.IssueType, i.StatusCategory };

        var active = linked.Where(x => x.CurrentId == x.EvidenceId)
            .Select(x => new { x.CurrentId, x.Id, x.IssueType, x.StatusCategory })
            .Union(bugLinks.Where(x => x.CurrentId == x.EvidenceId)
                .Select(x => new { x.CurrentId, x.Id, x.IssueType, x.StatusCategory }));
        var grouped = await active.GroupBy(x => new { x.CurrentId,
                Kind = x.IssueType == null || x.IssueType == "" ? "unknown" :
                    x.IssueType.ToLower() == "bug" ? "defect" : "work", x.StatusCategory })
            .Select(g => new { g.Key.CurrentId, g.Key.Kind, g.Key.StatusCategory, Count = g.Count() }).ToListAsync(ct);
        var stale = await linked.Where(x => x.EvidenceId != x.CurrentId).GroupBy(x => x.CurrentId)
            .Select(g => new { Id = g.Key, Count = g.Count() }).ToDictionaryAsync(x => x.Id, x => x.Count, ct);
        var staleBugs = await bugLinks.Where(x => x.EvidenceId != x.CurrentId).GroupBy(x => x.CurrentId)
            .Select(g => new { Id = g.Key, Count = g.Count() }).ToDictionaryAsync(x => x.Id, x => x.Count, ct);
        var lookup = grouped.ToLookup(x => x.CurrentId);
        var result = new Dictionary<Guid, RequirementJiraCoverageDTO>();
        foreach (var id in grouped.Select(x => x.CurrentId).Concat(stale.Keys).Concat(staleBugs.Keys).Distinct())
        {
            var work = lookup[id].Where(x => x.Kind == "work").ToArray();
            var bugs = lookup[id].Where(x => x.Kind == "defect").ToArray();
            result[id] = new(state, work.Sum(x => x.Count),
                work.Where(x => x.StatusCategory == "done").Sum(x => x.Count),
                work.Where(x => x.StatusCategory is "new" or "indeterminate").Sum(x => x.Count),
                work.Where(x => x.StatusCategory is not ("new" or "indeterminate" or "done")).Sum(x => x.Count),
                lookup[id].Where(x => x.Kind == "unknown").Sum(x => x.Count),
                bugs.Sum(x => x.Count), bugs.Where(x => x.StatusCategory is "new" or "indeterminate").Sum(x => x.Count),
                bugs.Where(x => x.StatusCategory == "done").Sum(x => x.Count),
                bugs.Where(x => x.StatusCategory is not ("new" or "indeterminate" or "done")).Sum(x => x.Count),
                stale.GetValueOrDefault(id) + staleBugs.GetValueOrDefault(id));
        }
        return result;
    }

    private static RequirementGitHubCoverageDTO EmptyMatrixGitHub(string state, GitHubLinkScope s) =>
        state is "available" or "partial" ?
            new(state, s.ReadActivity, s.ReadCode, s.ReadActivity ? 0 : null,
                s.ReadActivity ? 0 : null, s.ReadCode ? 0 : null, 0) : new(state, s.ReadActivity, s.ReadCode);

    private async Task<Dictionary<Guid, RequirementGitHubCoverageDTO>> MatrixGitHubAsync(Scope scope,
        IQueryable<TraceableRequirementDTO> selected, string state, GitHubLinkScope s, CancellationToken ct)
    {
        if (state is not ("available" or "partial")) return new();
        var links = db.Set<RequirementGitHubLink>().AsNoTracking().Where(l =>
            l.CompanyId == scope.CompanyId && l.ProjectId == scope.ProjectId);
        var linked = from l in links
            join r in selected on new { l.SourceId, l.RequirementId } equals new { r.SourceId, r.RequirementId }
            join g in GitHubItems(s) on new { l.BindingId, l.RepositoryId, l.Kind, l.EntityId }
                equals new { BindingId = g.Binding.Id, g.Binding.RepositoryId, g.Item.Kind, g.Item.EntityId }
            select new { CurrentId = r.EvidenceId, l.EvidenceId, l.GitHubSourceVersion,
                l.BindingId, l.Kind, l.EntityId, CurrentVersion = g.Item.SourceVersion };
        var confirmed = linked.Where(x => x.CurrentId == x.EvidenceId && x.GitHubSourceVersion == x.CurrentVersion)
            .Select(x => new { x.CurrentId, x.BindingId, x.Kind, x.EntityId }).Distinct();
        var groups = await confirmed.GroupBy(x => new { x.CurrentId, x.Kind })
            .Select(g => new { g.Key.CurrentId, g.Key.Kind, Count = g.Count() }).ToListAsync(ct);
        var stale = await linked.Where(x => x.CurrentId != x.EvidenceId || x.GitHubSourceVersion != x.CurrentVersion)
            .GroupBy(x => x.CurrentId).Select(g => new { Id = g.Key, Count = g.Count() })
            .ToDictionaryAsync(x => x.Id, x => x.Count, ct);
        var lookup = groups.ToLookup(x => x.CurrentId);
        var result = new Dictionary<Guid, RequirementGitHubCoverageDTO>();
        foreach (var id in groups.Select(x => x.CurrentId).Concat(stale.Keys).Distinct())
        {
            int Count(string kind) => lookup[id].Where(x => x.Kind == kind).Sum(x => x.Count);
            result[id] = new(state, s.ReadActivity, s.ReadCode,
                s.ReadActivity ? Count("commit") : null, s.ReadActivity ? Count("pull_request") : null,
                s.ReadCode ? Count("file") : null, stale.GetValueOrDefault(id));
        }
        return result;
    }

    private async Task<Dictionary<Guid, RequirementTestingCoverageDTO>> MatrixTestingAsync(Scope scope,
        IQueryable<TraceableRequirementDTO> selected, CancellationToken ct)
    {
        var tests = from t in db.Set<RequirementTestCase>().AsNoTracking()
            join r in selected on new { t.SourceId, t.RequirementId } equals new { r.SourceId, r.RequirementId }
            where t.CompanyId == scope.CompanyId && t.ProjectId == scope.ProjectId
            select new { t.Id, CurrentId = r.EvidenceId, t.EvidenceId };
        var counts = await tests.GroupBy(x => new { x.CurrentId, Current = x.EvidenceId == x.CurrentId })
            .Select(g => new { g.Key.CurrentId, g.Key.Current, Count = g.Count() }).ToListAsync(ct);
        var executions = db.Set<RequirementTestExecution>().AsNoTracking();
        var latest = from e in executions
            join t in tests.Where(x => x.EvidenceId == x.CurrentId) on e.TestCaseId equals t.Id
            where !executions.Any(x => x.TestCaseId == e.TestCaseId && x.Sequence > e.Sequence)
            select new { t.CurrentId, e.Outcome };
        var outcomes = await latest.GroupBy(x => new { x.CurrentId, x.Outcome })
            .Select(g => new { g.Key.CurrentId, g.Key.Outcome, Count = g.Count() }).ToListAsync(ct);
        var byId = outcomes.ToLookup(x => x.CurrentId);
        return counts.GroupBy(x => x.CurrentId).ToDictionary(g => g.Key, g =>
        {
            var current = g.Where(x => x.Current).Sum(x => x.Count);
            var old = g.Where(x => !x.Current).Sum(x => x.Count);
            var o = byId[g.Key];
            return MatrixTestCoverage(current, old, o.Sum(x => x.Count),
                o.Where(x => x.Outcome == "passed").Sum(x => x.Count),
                o.Where(x => x.Outcome == "failed").Sum(x => x.Count),
                o.Where(x => x.Outcome == "blocked").Sum(x => x.Count));
        });
    }

    private static RequirementTestingCoverageDTO MatrixTestCoverage(int total, int old, int executed,
        int passed, int failed, int blocked)
    {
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
