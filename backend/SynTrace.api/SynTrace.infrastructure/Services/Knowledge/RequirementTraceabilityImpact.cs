using System.Data;
using Microsoft.EntityFrameworkCore;
using SynTrace.Application.DTOs.Responses;
using SynTrace.Application.Exceptions;
using SynTrace.Domain.Entities.Knowledge;

namespace SynTrace.Infrastructure.Services.Knowledge;

public sealed partial class RequirementTraceabilityReadService
{
    // Compute review candidates from authoritative current rows. Historical
    // relationships are never silently promoted to current confirmed evidence.
    public async Task<RequirementImpactDTO> ReadImpactAsync(string projectId, Guid requirementId,
        int limit, CancellationToken ct)
    {
        if (limit is < 1 or > 100)
            throw new RequestFailureException(400, "Invalid impact result limit.");
        await using var tx = await db.Database.BeginTransactionAsync(IsolationLevel.Serializable, ct);
        var s = await ReadTestScopeAsync(projectId, requirementId, false, ct);
        var result = await ReadImpactCoreAsync(s, limit, ct);
        await tx.CommitAsync(ct);
        return result;
    }

    private async Task<RequirementImpactDTO> ReadImpactCoreAsync(TestScope s, int limit, CancellationToken ct)
    {
        var current = s.Requirement;
        var previous = await Visible(s.Scope, currentOnly: false)
            .Where(r => r.SourceId == current.SourceId && r.RequirementId == current.RequirementId &&
                r.SourceVersion < current.SourceVersion)
            .OrderByDescending(r => r.SourceVersion).ThenBy(r => r.EvidenceId).FirstOrDefaultAsync(ct);
        var change = new RequirementRevisionChangeDTO(previous?.SourceVersion, previous?.EvidenceId,
            previous?.Requirement, current.Requirement,
            previous is null ? null : !string.Equals(previous.Requirement, current.Requirement, StringComparison.Ordinal),
            previous is null ? null : !string.Equals(previous.Quote, current.Quote, StringComparison.Ordinal),
            previous is null ? "noPriorRevision" : "revised");

        var jira = await ReadJiraImpactAsync(s, limit, ct);
        var github = await ReadGitHubImpactAsync(s, limit, ct);
        var testing = await ReadTestImpactAsync(s, limit, ct);
        var state = jira.Total > 0 || github.Total > 0 || testing.Total > 0 ? "reviewRequired" :
            jira.State != "available" || github.State != "available" ||
            !github.CanReadActivity || !github.CanReadCode ? "partial" : "noVisibleReviewCandidates";
        return new(current.RequirementId, current.EvidenceId, current.SourceVersion, DateTime.UtcNow,
            change, jira, github, testing, state);
    }

    private async Task<RequirementJiraImpactDTO> ReadJiraImpactAsync(TestScope s, int limit, CancellationToken ct)
    {
        var (state, scope) = await ResolveCoverageJiraAsync(s, ct);
        if (scope is null) return new(state, null, [], false);
        var linked = from l in Links(scope).AsNoTracking()
                     join i in Issues(scope) on new { Id = l.JiraIssueId, ExternalId = l.IssueExternalId }
                         equals new { i.Id, i.ExternalId }
                     select new { l.EvidenceId, i.Id, i.Key, i.Summary, i.IssueType, i.Status };
        var defects = from l in DefectLinks(scope).AsNoTracking()
                      join i in DefectIssues(scope) on new { Id = l.JiraIssueId, ExternalId = l.IssueExternalId }
                          equals new { i.Id, i.ExternalId }
                      select new { l.EvidenceId, i.Id, i.Key, i.Summary, i.IssueType, i.Status };

        // A Jira item reconfirmed for the current revision is no longer a
        // requirement-link review candidate. Retest remains a separate concern.
        var all = linked.Union(defects);
        var confirmedIds = all.Where(x => x.EvidenceId == s.Requirement.EvidenceId).Select(x => x.Id);
        var candidates = all.Where(x => x.EvidenceId != s.Requirement.EvidenceId &&
                !confirmedIds.Contains(x.Id))
            .Select(x => new { x.Id, x.Key, x.Summary, x.IssueType, x.Status }).Distinct();
        var total = await candidates.CountAsync(ct);
        var rows = await candidates.OrderBy(x => x.Key).ThenBy(x => x.Id).Take(limit).ToListAsync(ct);
        var items = rows.Select(x => new RequirementJiraImpactItemDTO(x.Id, x.Key, x.Summary,
            x.IssueType, x.Status, string.Equals(x.IssueType, "bug", StringComparison.OrdinalIgnoreCase))).ToArray();
        return new(state, total, items, total > items.Length);
    }

    private async Task<RequirementGitHubImpactDTO> ReadGitHubImpactAsync(TestScope s, int limit, CancellationToken ct)
    {
        var (state, scope) = await ResolveCoverageGitHubAsync(s, ct);
        if (state is not ("available" or "partial"))
            return new(state, scope.ReadActivity, scope.ReadCode, null, [], false);
        var linked = from l in GitHubLinks(scope).AsNoTracking()
                     join g in GitHubItems(scope) on new { l.BindingId, l.RepositoryId, l.Kind, l.EntityId }
                         equals new { BindingId = g.Binding.Id, g.Binding.RepositoryId, g.Item.Kind, g.Item.EntityId }
                     select new { l.EvidenceId, l.GitHubSourceVersion, l.BindingId, l.Kind, l.EntityId,
                         g.Binding.FullName, CurrentVersion = g.Item.SourceVersion };
        var groups = linked.GroupBy(x => new { x.BindingId, x.Kind, x.EntityId, x.FullName, x.CurrentVersion })
            .Select(g => new
            {
                g.Key.BindingId, g.Key.Kind, g.Key.EntityId, g.Key.FullName, g.Key.CurrentVersion,
                HasConfirmed = g.Count(x => x.EvidenceId == s.Requirement.EvidenceId &&
                    x.GitHubSourceVersion == g.Key.CurrentVersion) > 0,
                HasCurrentRequirement = g.Count(x => x.EvidenceId == s.Requirement.EvidenceId) > 0,
                HasCurrentGitHub = g.Count(x => x.GitHubSourceVersion == g.Key.CurrentVersion) > 0
            }).Where(x => !x.HasConfirmed);
        var total = await groups.CountAsync(ct);
        var rows = await groups.OrderBy(x => x.BindingId).ThenBy(x => x.Kind)
            .ThenBy(x => x.EntityId).Take(limit).ToListAsync(ct);
        var items = rows.Select(x => new RequirementGitHubImpactItemDTO(x.BindingId, x.FullName,
            x.Kind, x.EntityId, x.CurrentVersion, x.HasCurrentRequirement && x.HasCurrentGitHub
                ? "confirmationPairChanged" : x.HasCurrentRequirement ? "githubRevisionChanged" :
                x.HasCurrentGitHub ? "requirementRevisionChanged" : "bothRevisionsChanged")).ToArray();
        return new(state, scope.ReadActivity, scope.ReadCode, total, items, total > items.Length);
    }

    private async Task<RequirementTestImpactDTO> ReadTestImpactAsync(TestScope s, int limit, CancellationToken ct)
    {
        var query = TestCases(s).AsNoTracking().Where(x => x.EvidenceId != s.Requirement.EvidenceId);
        var total = await query.CountAsync(ct);
        var rows = await query.OrderByDescending(x => x.SourceVersion).ThenBy(x => x.Id)
            .Take(limit).Select(x => new { x.Id, x.EvidenceId, x.SourceVersion, x.Title }).ToListAsync(ct);
        var ids = rows.Select(x => x.Id).ToArray();
        var latest = await db.Set<RequirementTestExecution>().AsNoTracking()
            .Where(x => ids.Contains(x.TestCaseId) && !db.Set<RequirementTestExecution>()
                .Any(y => y.TestCaseId == x.TestCaseId && y.Sequence > x.Sequence))
            .ToDictionaryAsync(x => x.TestCaseId, x => x.Outcome, ct);
        var items = rows.Select(x => new RequirementTestImpactItemDTO(x.Id, x.EvidenceId,
            x.SourceVersion, x.Title, latest.GetValueOrDefault(x.Id))).ToArray();
        return new(total, items, total > items.Length);
    }
}
