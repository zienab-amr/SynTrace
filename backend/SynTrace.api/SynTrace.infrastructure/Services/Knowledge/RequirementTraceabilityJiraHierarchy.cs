using System.Data;
using Microsoft.EntityFrameworkCore;
using SynTrace.Application.DTOs.Responses;
using SynTrace.Application.Exceptions;
using SynTrace.Domain.Entities;

namespace SynTrace.Infrastructure.Services.Knowledge;

public sealed partial class RequirementTraceabilityReadService
{
    // Bounded traversal over real synchronized parent IDs. Never traverse outside
    // the currently mapped project or count related issues as direct evidence.
    public async Task<RequirementJiraHierarchyDTO> ReadJiraHierarchyAsync(string projectId,
        Guid requirementId, int depth, int limit, CancellationToken ct)
    {
        if (depth is < 1 or > 5 || limit is < 1 or > 200)
            throw new RequestFailureException(400, "Invalid hierarchy depth or limit.");
        await using var tx = await db.Database.BeginTransactionAsync(IsolationLevel.Serializable, ct);
        var scope = await ReadJiraLinkScopeAsync(projectId, requirementId, false, ct);
        var result = await ReadJiraHierarchyCoreAsync(scope, depth, limit, ct);
        await tx.CommitAsync(ct);
        return result;
    }

    private async Task<RequirementJiraHierarchyDTO> ReadJiraHierarchyCoreAsync(JiraLinkScope scope,
        int depth, int limit, CancellationToken ct)
    {
        var issues = Issues(scope);
        var roots = await (from link in Links(scope).AsNoTracking()
                           join issue in issues on new { Id = link.JiraIssueId, ExternalId = link.IssueExternalId }
                               equals new { issue.Id, issue.ExternalId }
                           group link by issue.Id into g
                           orderby g.Key
                           select new { Id = g.Key, Confirmed = g.Any(l => l.EvidenceId == scope.Requirement.EvidenceId) })
            .Take(limit + 1).ToListAsync(ct);
        var limited = roots.Count > limit;
        var direct = roots.Take(limit).ToDictionary(x => x.Id,
            x => x.Confirmed ? "confirmed" : "needsReview", StringComparer.Ordinal);
        var rootIds = direct.Keys.ToArray();
        var initial = await issues.Where(i => rootIds.Contains(i.Id)).ToListAsync(ct);
        var nodes = initial.ToDictionary(i => i.ExternalId, StringComparer.Ordinal);
        var ancestors = initial.ToArray();
        var descendants = initial.ToArray();
        var expandedUp = new HashSet<string>(StringComparer.Ordinal);
        var expandedDown = new HashSet<string>(StringComparer.Ordinal);

        for (var level = 0; level < depth; level++)
        {
            var parentIds = ancestors.Where(i => expandedUp.Add(i.ExternalId) && i.ParentKnown &&
                    i.ParentExternalId != null)
                .Select(i => i.ParentExternalId!).Distinct(StringComparer.Ordinal).ToArray();
            var childParentIds = descendants.Where(i => expandedDown.Add(i.ExternalId))
                .Select(i => i.ExternalId).ToArray();
            if (parentIds.Length == 0 && childParentIds.Length == 0) break;

            // Search upwards and downwards independently; do not include siblings
            // of a linked issue merely because their parent was encountered.
            var parents = await issues.Where(i => parentIds.Contains(i.ExternalId))
                .OrderBy(i => i.ExternalId).Take(limit + 1).ToListAsync(ct);
            var children = await issues.Where(i => i.ParentKnown && i.ParentExternalId != null &&
                    childParentIds.Contains(i.ParentExternalId))
                .OrderBy(i => i.ExternalId).Take(limit + 1).ToListAsync(ct);
            if (parents.Count > limit || children.Count > limit) limited = true;

            JiraIssue[] Add(IEnumerable<JiraIssue> rows)
            {
                var accepted = new List<JiraIssue>();
                foreach (var item in rows)
                {
                    if (nodes.TryGetValue(item.ExternalId, out var existing))
                    {
                        accepted.Add(existing);
                        continue;
                    }
                    if (nodes.Count >= limit) { limited = true; continue; }
                    nodes.Add(item.ExternalId, item);
                    accepted.Add(item);
                }
                return accepted.ToArray();
            }
            ancestors = Add(parents);
            descendants = Add(children);
        }

        // A depth cut is not a complete graph. Probe only within the same scope.
        var boundary = descendants.Select(i => i.ExternalId).ToArray();
        var visibleIds = nodes.Keys.ToArray();
        if (nodes.Values.Any(i => i.ParentKnown && i.ParentExternalId != null &&
                !nodes.ContainsKey(i.ParentExternalId)) ||
            (boundary.Length > 0 && await issues.AnyAsync(i => i.ParentKnown &&
                i.ParentExternalId != null && boundary.Contains(i.ParentExternalId) &&
                !visibleIds.Contains(i.ExternalId), ct)))
            limited = true;

        var edges = new List<RequirementJiraHierarchyEdgeDTO>();
        var cards = new List<RequirementJiraHierarchyNodeDTO>();
        bool HasCycle(JiraIssue start)
        {
            var seen = new HashSet<string>(StringComparer.Ordinal) { start.ExternalId };
            var cursor = start;
            while (cursor.ParentKnown && cursor.ParentExternalId is { } parent &&
                   nodes.TryGetValue(parent, out var next))
            {
                if (!seen.Add(parent)) return true;
                cursor = next;
            }
            return false;
        }

        var partial = limited;
        foreach (var node in nodes.Values.OrderBy(i => i.ExternalId, StringComparer.Ordinal))
        {
            string state;
            if (!node.ParentKnown) state = "unknown";
            else if (node.ParentExternalId is null) state = "root";
            else if (!nodes.TryGetValue(node.ParentExternalId, out var parent)) state = "unresolved";
            else if (HasCycle(node)) state = "invalid";
            else
            {
                state = "linked";
                edges.Add(new(parent.Id, node.Id));
            }
            if (state is "unknown" or "unresolved" or "invalid") partial = true;
            cards.Add(new(node.Id, node.Key, node.Summary, node.IssueType, node.Status,
                node.StatusCategory, state, direct.GetValueOrDefault(node.Id)));
        }
        return new(scope.Requirement.RequirementId, scope.Requirement.EvidenceId, cards, edges, limited,
            partial ? "partial" : "available");
    }
}
