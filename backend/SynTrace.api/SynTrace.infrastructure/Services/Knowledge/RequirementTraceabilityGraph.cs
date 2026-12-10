using System.Data;
using System.Security.Cryptography;
using System.Text.Json;
using Microsoft.EntityFrameworkCore;
using SynTrace.Application.DTOs.Responses;
using SynTrace.Application.Exceptions;
using SynTrace.Domain.Entities.Knowledge;

namespace SynTrace.Infrastructure.Services.Knowledge;

public sealed partial class RequirementTraceabilityReadService
{
    // Every expansion reauthorizes the actual employee. Never consume tenant-wide
    // replication records as user-visible graph nodes. All reads share one SQL transaction.
    public async Task<TraceabilityGraphDTO> ReadGraphAsync(string projectId, Guid requirementId,
        string section, int offset, int limit, int depth, string? expectedGraphRevision, CancellationToken ct)
    {
        if (section is not ("all" or "versions" or "jira" or "github" or "testing" or "defects" or "delivery" or "hierarchy") ||
            offset < 0 || offset > int.MaxValue - 100 || limit is < 1 or > 50 || depth is < 1 or > 5 ||
            ((section is "all" or "hierarchy") && offset != 0) ||
            (offset > 0 && expectedGraphRevision is null) ||
            (expectedGraphRevision is not null && (expectedGraphRevision.Length != 64 ||
                !expectedGraphRevision.All(Uri.IsHexDigit))))
            throw new RequestFailureException(400, "Invalid graph expansion or pagination.");

        await using var tx = await db.Database.BeginTransactionAsync(IsolationLevel.Serializable, ct);
        var s = await ReadTestScopeAsync(projectId, requirementId, false, ct);
        var r = s.Requirement;
        var grants = await permissions.LoadAsync(s.Scope.CompanyId, employee.EmployeeId, ct)
            ?? throw new RequestFailureException(403, "Traceability access is restricted.");
        var watermark = await db.Set<TraceabilityChange>().AsNoTracking()
            .Where(x => x.CompanyId == s.Scope.CompanyId).MaxAsync(x => (long?)x.Id, ct) ?? 0;
        var lifecycle = await db.Companies.IgnoreQueryFilters().AsNoTracking()
            .Where(c => c.CompanyId == s.Scope.CompanyId).Select(c => c.LifecycleRevision).SingleAsync(ct);
        var revision = Convert.ToHexString(SHA256.HashData(JsonSerializer.SerializeToUtf8Bytes(new
        {
            Contract = 1, s.Scope.CompanyId, s.Scope.ProjectId, s.Scope.ClientId, s.Scope.JiraProjectId,
            EmployeeId = employee.EmployeeId, r.SourceId, r.RequirementId, r.EvidenceId, watermark, lifecycle,
            Permissions = grants.Permissions.OrderBy(x => x, StringComparer.Ordinal).ToArray()
        })));
        if (expectedGraphRevision is not null && expectedGraphRevision != revision)
            throw new RequestFailureException(409, "Traceability graph changed. Reload the graph before expanding.");

        var nodes = new Dictionary<string, TraceabilityGraphNodeDTO>(StringComparer.Ordinal);
        var edges = new Dictionary<string, TraceabilityGraphEdgeDTO>(StringComparer.Ordinal);
        var sections = new List<TraceabilityGraphSectionDTO>();
        string Id(string type, params string[] parts) => type + ":" +
            Convert.ToHexString(SHA256.HashData(JsonSerializer.SerializeToUtf8Bytes(
                new { s.Scope.CompanyId, s.Scope.ProjectId, Type = type, Parts = parts })));
        string Node(string type, string label, object data, params string[] parts)
        {
            var id = Id(type, parts);
            nodes.TryAdd(id, new(id, type, label, data));
            return id;
        }
        void Edge(string source, string target, string type, string state, Guid? evidenceId = null,
            int? sourceVersion = null, string discriminator = "", object? data = null)
        {
            var id = Id("edge", source, target, type, discriminator);
            edges.TryAdd(id, new(id, source, target, type, state, evidenceId, sourceVersion, data));
        }
        var root = Node("requirement", r.Requirement, new
        {
            r.RequirementId, r.EvidenceId, r.SourceId, r.SourceVersion, r.SourceKind, r.SourceTitle,
            r.ApprovedAtUtc
        }, requirementId.ToString("D"));
        bool Include(string name) => section == "all" || section == name;
        string LinkState(Guid evidenceId) => evidenceId == r.EvidenceId ? "confirmed" : "needsReview";
        async Task<List<T>> Page<T>(string name, string state, IQueryable<T> query)
        {
            var total = await query.CountAsync(ct);
            var rows = await query.Skip(offset).Take(limit).ToListAsync(ct);
            var next = TestNext(offset, rows.Count, total);
            sections.Add(new(name, state, total, offset, limit, next, next.HasValue || offset > 0));
            return rows;
        }
        void Unavailable(string name, string state) =>
            sections.Add(new(name, state, null, offset, limit, null, false));

        if (Include("versions"))
        {
            var history = Visible(s.Scope, currentOnly: false)
                .Where(x => x.SourceId == r.SourceId && x.RequirementId == requirementId &&
                    x.SourceVersion <= r.SourceVersion)
                .OrderByDescending(x => x.SourceVersion).ThenBy(x => x.EvidenceId);
            foreach (var v in await Page("versions", "available", history))
            {
                var node = Node("requirement_version", $"Version {v.SourceVersion}", new
                {
                    v.RequirementId, v.EvidenceId, v.SourceId, v.SourceVersion, v.Requirement,
                    v.SourceTitle, v.SourceKind, v.ApprovedAtUtc
                }, v.SourceId.ToString("D"), v.EvidenceId.ToString("D"));
                Edge(root, node, "has_version", v.EvidenceId == r.EvidenceId ? "current" : "historical",
                    v.EvidenceId, v.SourceVersion);
            }
        }

        var (jiraState, jira) = await ResolveCoverageJiraAsync(s, ct);
        var (githubState, github) = await ResolveCoverageGitHubAsync(s, ct);
        string JiraNode(string issueId, string key, string? summary, string? issueType,
            string? status, string? statusCategory)
        {
            var type = string.Equals(issueType, "bug", StringComparison.OrdinalIgnoreCase) ? "jira_bug" : "jira_issue";
            return Node(type, key + (string.IsNullOrWhiteSpace(summary) ? "" : " — " + summary),
                new { issueId, issueKey = key, issueType, status, statusCategory, connectionId = jira!.ConnectionId },
                jira!.ConnectionId, issueId);
        }

        if (Include("jira"))
        {
            if (jira is null) Unavailable("jira", jiraState);
            else
            {
                var query = from l in Links(jira).AsNoTracking()
                    join i in Issues(jira) on new { Id = l.JiraIssueId, ExternalId = l.IssueExternalId }
                        equals new { i.Id, i.ExternalId }
                    orderby l.CreatedAtUtc descending, l.Id
                    select new { Link = l, i.Id, i.Key, i.Summary, i.IssueType, i.Status, i.StatusCategory };
                foreach (var x in await Page("jira", jiraState, query))
                {
                    var target = JiraNode(x.Id, x.Key, x.Summary, x.IssueType, x.Status, x.StatusCategory);
                    Edge(root, target, "jira_link", LinkState(x.Link.EvidenceId), x.Link.EvidenceId,
                        x.Link.SourceVersion, x.Link.Id, new { linkId = x.Link.Id });
                }
            }
        }

        if (Include("hierarchy"))
        {
            if (jira is null) Unavailable("hierarchy", jiraState);
            else
            {
                var hierarchy = await ReadJiraHierarchyCoreAsync(jira, depth, limit, ct);
                var ids = new Dictionary<string, string>(StringComparer.Ordinal);
                foreach (var item in hierarchy.Nodes)
                {
                    var id = JiraNode(item.Id, item.IssueKey, item.Summary, item.IssueType, item.Status, item.StatusCategory);
                    ids[item.Id] = id;
                    // A direct root summary connects otherwise separate hierarchy pages.
                    // It is not an additional confirmation or a link record.
                    if (item.LinkState is not null)
                        Edge(root, id, "hierarchy_root", item.LinkState, data: new { summaryOnly = true });
                }
                foreach (var e in hierarchy.Edges)
                    if (ids.TryGetValue(e.ParentId, out var parent) && ids.TryGetValue(e.ChildId, out var child))
                        Edge(parent, child, "parent_of", "synchronized");
                sections.Add(new("hierarchy", jiraState == "available" ? hierarchy.State : "partial",
                    null, 0, limit, null, hierarchy.Limited));
            }
        }

        if (Include("github"))
        {
            if (githubState is not ("available" or "partial")) Unavailable("github", githubState);
            else
            {
                var query = from l in GitHubLinks(github).AsNoTracking()
                    join g in GitHubItems(github) on new { l.BindingId, l.RepositoryId, l.Kind, l.EntityId }
                        equals new { BindingId = g.Binding.Id, g.Binding.RepositoryId, g.Item.Kind, g.Item.EntityId }
                    orderby l.CreatedAtUtc descending, l.Id
                    select new { Link = l, Item = g };
                foreach (var x in await Page("github", githubState, query))
                {
                    var g = GitHubDTO(x.Link, x.Item, github);
                    var target = Node("github_" + g.Kind, g.Label ?? g.EntityId, new
                    {
                        g.BindingId, g.Repository, repositoryId = g.RepositoryId.ToString(System.Globalization.CultureInfo.InvariantCulture),
                        g.Kind, g.EntityId, g.Url, g.ActivityState, g.MergedAt,
                        currentGitHubSourceVersion = g.CurrentGitHubSourceVersion.ToString(System.Globalization.CultureInfo.InvariantCulture)
                    }, g.BindingId, g.Kind, g.EntityId);
                    Edge(root, target, "github_link", g.State, g.EvidenceId, g.SourceVersion, g.LinkId,
                        new { g.LinkId, confirmedGitHubSourceVersion =
                            g.ConfirmedGitHubSourceVersion.ToString(System.Globalization.CultureInfo.InvariantCulture) });
                }
            }
        }

        string AddTest(RequirementTestCase test)
        {
            var target = Node("test_case", test.Title, new
            {
                testCaseId = test.Id, test.EvidenceId, test.SourceVersion, test.CreatedAtUtc
            }, test.Id.ToString("D"));
            Edge(root, target, "has_test_case", test.EvidenceId == r.EvidenceId ? "current" : "needsReview",
                test.EvidenceId, test.SourceVersion);
            return target;
        }
        string AddExecution(RequirementTestCase test, RequirementTestExecution run, bool latest)
        {
            var testNode = AddTest(test);
            var execution = Node("test_execution", "Execution " + run.Sequence + ": " + run.Outcome, new
            {
                executionId = run.Id, run.TestCaseId, run.Sequence, run.Outcome, run.RecordedAtUtc,
                evidenceType = "manualReported"
            }, run.Id.ToString("D"));
            Edge(testNode, execution, "has_execution", latest ? "latestReported" : "historical",
                test.EvidenceId, test.SourceVersion);
            return execution;
        }
        if (Include("testing"))
        {
            var cases = await Page("testing", "available", TestCases(s).AsNoTracking()
                .OrderByDescending(x => x.CreatedAtUtc).ThenBy(x => x.Id));
            var caseIds = cases.Select(x => x.Id).ToArray();
            var latest = await db.Set<RequirementTestExecution>().AsNoTracking()
                .Where(e => caseIds.Contains(e.TestCaseId) && !db.Set<RequirementTestExecution>()
                    .Any(x => x.TestCaseId == e.TestCaseId && x.Sequence > e.Sequence))
                .ToDictionaryAsync(x => x.TestCaseId, ct);
            foreach (var test in cases)
            {
                AddTest(test);
                if (latest.TryGetValue(test.Id, out var run)) AddExecution(test, run, true);
            }
        }

        if (Include("defects"))
        {
            if (jira is null) Unavailable("defects", jiraState);
            else
            {
                var query = from l in DefectLinks(jira).AsNoTracking()
                    join i in DefectIssues(jira) on new { Id = l.JiraIssueId, ExternalId = l.IssueExternalId }
                        equals new { i.Id, i.ExternalId }
                    orderby l.CreatedAtUtc descending, l.Id
                    select new { Link = l, Issue = i };
                var rows = await Page("defects", jiraState, query);
                var tests = await ReadDefectTestsAsync(jira, rows.Select(x => x.Link.TestExecutionId)
                    .OfType<Guid>().Distinct().ToArray(), ct);
                foreach (var x in rows)
                {
                    var l = x.Link;
                    var i = x.Issue;
                    var test = l.TestExecutionId is Guid id ? tests.GetValueOrDefault(id) : null;
                    if (test?.Test.EvidenceId != l.EvidenceId) test = null;
                    var d = DefectDTO(l, i, jira, test);
                    var target = JiraNode(i.Id, i.Key, i.Summary, i.IssueType, i.Status, i.StatusCategory);
                    Edge(root, target, "defect_link", d.LinkState, l.EvidenceId, l.SourceVersion, l.Id,
                        new { d.LinkId, d.DefectState, d.RetestState, d.LatestTestOutcome, d.TestCaseId, d.TestExecutionId });
                    if (test is not null)
                    {
                        var failed = AddExecution(test.Test, test.Failed, test.Latest?.Id == test.Failed.Id);
                        Edge(target, failed, "observed_in", "manualReported", l.EvidenceId,
                            l.SourceVersion, l.Id, new { linkId = l.Id });
                        if (test.Latest is not null) AddExecution(test.Test, test.Latest, true);
                    }
                }
            }
        }

        if (Include("delivery"))
        {
            if (!s.Scope.ReadJira || !github.ReadActivity || !github.ReadCode)
                Unavailable("delivery", "restricted");
            else
            {
                var all = DeliveryDecisions(s).AsNoTracking();
                foreach (var d in await Page("delivery", "notEvaluated", all.OrderByDescending(x => x.Sequence)))
                {
                    var target = Node("delivery_decision", "Recorded " + d.Decision, new
                    {
                        decisionId = d.Id, d.EvidenceId, d.SourceVersion, d.Sequence, d.Decision, d.ReviewedAtUtc,
                        verificationType = "manualReviewerAttestation", evaluationState = "notEvaluated"
                    }, d.Id.ToString("D"));
                    Edge(root, target, "recorded_decision", d.EvidenceId == r.EvidenceId ? "recorded" : "historical",
                        d.EvidenceId, d.SourceVersion);
                }
            }
        }

        await tx.CommitAsync(ct);
        return new(1, s.Scope.ProjectId, requirementId, r.EvidenceId, r.SourceVersion, root,
            revision, DateTime.UtcNow, nodes.Values.ToArray(), edges.Values.ToArray(), sections,
            github.ReadActivity, github.ReadCode);
    }
}
