using System.Data;
using System.Security.Cryptography;
using System.Text.Json;
using Microsoft.EntityFrameworkCore;
using SynTrace.Application.DTOs.Requests;
using SynTrace.Application.DTOs.Responses;
using SynTrace.Application.Exceptions;
using SynTrace.Domain.Entities.Knowledge;

namespace SynTrace.Infrastructure.Services.Knowledge;

public sealed partial class RequirementTraceabilityReadService
{
    // Trusted service boundary; re-resolve employee grants and project membership
    // from SQL on every call. No caller-provided grant list or Neo4j data is trusted.
    public async Task<object> ReadForAssistantAsync(AssistantTraceabilityReadRequest input, CancellationToken ct)
    {
        static bool ValidId(string value) => !string.IsNullOrWhiteSpace(value) &&
            value.Length <= 450 && value == value.Trim() && !value.Any(char.IsControl);
        static bool ValidRevision(string value) => value.Length == 64 && value.All(Uri.IsHexDigit);
        if (!ValidId(input.CompanyId) || !ValidId(input.EmployeeId) || !ValidId(input.ProjectId) ||
            !ValidRevision(input.AuthorizationRevision) ||
            (input.ExpectedReadRevision is not null && !ValidRevision(input.ExpectedReadRevision)) ||
            input.Operation is not ("search" or "evaluate") ||
            input.View is not ("all" or "coverage" or "impact" or "delivery" or "evidence") ||
            input.SourceKind is not (null or KnowledgeSourceKind.Requirements or KnowledgeSourceKind.MeetingNotes) ||
            input.Search is { Length: > 200 } || input.Limit is < 1 or > 20 ||
            input.Offset < 0 || input.Offset > int.MaxValue - 100 ||
            (input.Offset > 0 && input.ExpectedReadRevision is null) ||
            (input.Operation == "evaluate" && (input.RequirementId is null || input.RequirementId == Guid.Empty ||
                input.Offset != 0)) || input.ExpectedEvidenceId == Guid.Empty)
            throw new RequestFailureException(400, "Invalid assistant traceability request.");

        await using var tx = await db.Database.BeginTransactionAsync(IsolationLevel.Serializable, ct);
        var scope = await ReadScopeForAsync(input.CompanyId, input.EmployeeId, input.ProjectId,
            input.SourceKind, ct, input.AuthorizationRevision);
        var watermark = await db.Set<TraceabilityChange>().AsNoTracking()
            .Where(x => x.CompanyId == scope.CompanyId).MaxAsync(x => (long?)x.Id, ct) ?? 0;
        var lifecycle = await db.Companies.IgnoreQueryFilters().AsNoTracking()
            .Where(c => c.CompanyId == scope.CompanyId).Select(c => c.LifecycleRevision).SingleAsync(ct);
        var revision = Convert.ToHexString(SHA256.HashData(JsonSerializer.SerializeToUtf8Bytes(new
        {
            Contract = 1, scope.CompanyId, scope.ProjectId, scope.ClientId, scope.JiraProjectId,
            scope.ActorId, input.AuthorizationRevision, watermark, lifecycle
        })));
        if (input.ExpectedReadRevision is not null &&
            !string.Equals(input.ExpectedReadRevision, revision, StringComparison.Ordinal))
            throw new RequestFailureException(409, "Traceability evidence changed. Reload before answering.");

        var rows = Visible(scope);
        if (input.SourceKind is { } kind) rows = rows.Where(r => r.SourceKind == kind);
        object Citation(TraceableRequirementDTO r) => new
        {
            sourceType = "requirement", r.ProjectId, r.SourceId, r.RequirementId, r.EvidenceId,
            r.SourceVersion, r.SourceKind, r.SourceTitle, r.Quote, r.QuoteOffset, r.ApprovedAtUtc
        };
        object result;
        if (input.Operation == "search")
        {
            if (!string.IsNullOrWhiteSpace(input.Search))
            {
                var term = input.Search.Trim();
                rows = rows.Where(r => r.Requirement.Contains(term) || r.SourceTitle.Contains(term));
            }
            if (input.RequirementId is Guid id) rows = rows.Where(r => r.RequirementId == id);
            var total = await rows.CountAsync(ct);
            var page = await rows.OrderByDescending(r => r.ApprovedAtUtc).ThenBy(r => r.RequirementId)
                .Skip(input.Offset).Take(input.Limit).ToListAsync(ct);
            result = new { items = page.Select(r => new { r.Requirement, citation = Citation(r) }).ToArray(),
                total, offset = input.Offset, limit = input.Limit,
                nextOffset = TestNext(input.Offset, page.Count, total) };
        }
        else
        {
            var r = await rows.SingleOrDefaultAsync(x => x.RequirementId == input.RequirementId, ct)
                ?? throw new RequestFailureException(404, "Published requirement not found.");
            if (input.ExpectedEvidenceId is Guid expected) RequireTestRevision(new TestScope(scope, r), expected);
            var s = new TestScope(scope, r);
            bool Include(string view) => input.View == "all" || input.View == view;
            RequirementCoverageDTO? coverage = null;
            RequirementImpactDTO? impact = null;
            object? delivery = null;
            object? evidence = null;
            if (Include("coverage"))
                coverage = new(r.RequirementId, r.EvidenceId, r.SourceVersion, DateTime.UtcNow,
                    await ReadJiraCoverageAsync(s, ct), await ReadGitHubCoverageAsync(s, ct),
                    await ReadTestingCoverageAsync(s, ct));
            if (Include("impact")) impact = await ReadImpactCoreAsync(s, input.Limit, ct);
            if (Include("delivery"))
            {
                var assessment = await AssessDeliveryAsync(s, ct);
                var latest = await DeliveryDecisions(s).AsNoTracking().OrderByDescending(x => x.Sequence)
                    .FirstOrDefaultAsync(ct);
                var evaluated = DeliveryDTO(s, assessment, latest);
                // Never expose reviewer notes or fingerprints to the model when
                // the decision state and current blockers are sufficient.
                delivery = new { evaluated.State, evaluated.Blockers, evaluated.VerificationType,
                    latestDecision = evaluated.LatestDecision is { } d ? new
                    { d.DecisionId, d.EvidenceId, d.SourceVersion, d.Sequence, d.Decision, d.ReviewedAtUtc } : null };
            }
            if (Include("evidence")) evidence = await ReadAssistantEvidenceAsync(s, input.Limit, ct);
            result = new { r.Requirement, citation = Citation(r), coverage, impact, delivery, evidence };
        }
        await tx.CommitAsync(ct);
        return new { contractVersion = 1, source = "authoritativeSql", input.CompanyId, input.EmployeeId,
            input.ProjectId, input.Operation, input.View, readRevision = revision,
            traceabilityCursor = watermark.ToString(System.Globalization.CultureInfo.InvariantCulture),
            calculatedAtUtc = DateTime.UtcNow, result };
    }

    private async Task<object> ReadAssistantEvidenceAsync(TestScope s, int limit, CancellationToken ct)
    {
        var (jiraState, jira) = await ResolveCoverageJiraAsync(s, ct);
        var (githubState, github) = await ResolveCoverageGitHubAsync(s, ct);
        object jiraEvidence = new { state = jiraState, total = (int?)null, items = Array.Empty<object>(), limited = false };
        object defects = new { state = jiraState, total = (int?)null, items = Array.Empty<object>(), limited = false };
        if (jira is not null)
        {
            var links = from l in Links(jira).AsNoTracking()
                        join i in Issues(jira) on new { Id = l.JiraIssueId, ExternalId = l.IssueExternalId }
                            equals new { i.Id, i.ExternalId }
                        orderby l.CreatedAtUtc descending, l.Id
                        select new { Link = l, Issue = i };
            var rows = await links.Take(limit + 1).ToListAsync(ct);
            jiraEvidence = new { state = jiraState, total = await links.CountAsync(ct),
                items = rows.Take(limit).Select(x => new
                {
                    linkId = x.Link.Id, x.Link.EvidenceId, x.Link.SourceVersion, issueId = x.Issue.Id,
                    issueKey = x.Issue.Key, x.Issue.Summary, x.Issue.IssueType, x.Issue.Status, x.Issue.StatusCategory,
                    state = x.Link.EvidenceId == s.Requirement.EvidenceId ? "confirmed" : "needsReview"
                }).ToArray(), limited = rows.Count > limit };
            var bugs = from l in DefectLinks(jira).AsNoTracking()
                       join i in DefectIssues(jira) on new { Id = l.JiraIssueId, ExternalId = l.IssueExternalId }
                           equals new { i.Id, i.ExternalId }
                       orderby l.CreatedAtUtc descending, l.Id
                       select new { Link = l, Issue = i };
            var bugRows = await bugs.Take(limit + 1).ToListAsync(ct);
            var page = bugRows.Take(limit).ToArray();
            var tests = await ReadDefectTestsAsync(jira, page.Select(x => x.Link.TestExecutionId)
                .OfType<Guid>().Distinct().ToArray(), ct);
            defects = new { state = jiraState, total = await bugs.CountAsync(ct), limited = bugRows.Count > limit,
                items = page.Select(x =>
                {
                    var test = x.Link.TestExecutionId is Guid id ? tests.GetValueOrDefault(id) : null;
                    if (test?.Test.EvidenceId != x.Link.EvidenceId) test = null;
                    var d = DefectDTO(x.Link, x.Issue, jira, test);
                    return new { d.LinkId, d.EvidenceId, d.SourceVersion, d.IssueKey, d.Summary,
                        d.DefectState, d.LinkState, d.RetestState, d.TestCaseId, d.TestExecutionId, d.LatestTestOutcome };
                }).ToArray() };
        }
        object githubEvidence = new { state = githubState, github.ReadActivity, github.ReadCode,
            total = (int?)null, items = Array.Empty<object>(), limited = false };
        if (githubState is "available" or "partial")
        {
            var links = from l in GitHubLinks(github).AsNoTracking()
                        join g in GitHubItems(github) on new { l.BindingId, l.RepositoryId, l.Kind, l.EntityId }
                            equals new { BindingId = g.Binding.Id, g.Binding.RepositoryId, g.Item.Kind, g.Item.EntityId }
                        orderby l.CreatedAtUtc descending, l.Id
                        select new { Link = l, Item = g };
            var rows = await links.Take(limit + 1).ToListAsync(ct);
            githubEvidence = new { state = githubState, github.ReadActivity, github.ReadCode,
                total = await links.CountAsync(ct), limited = rows.Count > limit,
                items = rows.Take(limit).Select(x =>
                {
                    var g = GitHubDTO(x.Link, x.Item, github);
                    return new { g.LinkId, g.EvidenceId, g.SourceVersion, g.BindingId, g.Repository,
                        g.Kind, g.EntityId, g.ConfirmedGitHubSourceVersion, g.CurrentGitHubSourceVersion,
                        g.State, g.Label, g.ActivityState, g.MergedAt, g.Url };
                }).ToArray() };
        }
        var cases = TestCases(s).AsNoTracking();
        var caseRows = await cases.OrderByDescending(t => t.CreatedAtUtc).ThenBy(t => t.Id)
            .Take(limit + 1).ToListAsync(ct);
        var visibleCases = caseRows.Take(limit).ToArray();
        var ids = visibleCases.Select(t => t.Id).ToArray();
        var runs = await db.Set<RequirementTestExecution>().AsNoTracking()
            .Where(e => ids.Contains(e.TestCaseId) && !db.Set<RequirementTestExecution>()
                .Any(x => x.TestCaseId == e.TestCaseId && x.Sequence > e.Sequence))
            .ToDictionaryAsync(e => e.TestCaseId, ct);
        return new { jira = jiraEvidence, github = githubEvidence, defects,
            testing = new { total = await cases.CountAsync(ct), limited = caseRows.Count > limit,
                items = visibleCases.Select(t => new
                {
                    testCaseId = t.Id, t.EvidenceId, t.SourceVersion, t.Title,
                    state = t.EvidenceId == s.Requirement.EvidenceId ? "current" : "needsReview",
                    latestExecution = runs.TryGetValue(t.Id, out var e) ? new
                    { executionId = e.Id, e.TestCaseId, e.Sequence, e.Outcome, e.RecordedAtUtc,
                        evidenceType = "manualReported" } : null
                }).ToArray() } };
    }
}
