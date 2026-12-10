using System.Data;
using System.Security.Cryptography;
using System.Text.Json;
using Microsoft.EntityFrameworkCore;
using SynTrace.Application.DTOs.Requests;
using SynTrace.Application.DTOs.Responses;
using SynTrace.Application.Exceptions;
using SynTrace.Domain.Entities.Knowledge;
using SynTrace.Infrastructure.Services.Authorization;

namespace SynTrace.Infrastructure.Services.Knowledge;

public sealed partial class RequirementTraceabilityReadService
{
    private const int DeliveryEvidenceLimit = 500;
    private sealed record DeliveryAssessment(string? Fingerprint, IReadOnlyList<string> Blockers);
    private IQueryable<RequirementDeliveryDecision> DeliveryDecisions(TestScope s) =>
        db.Set<RequirementDeliveryDecision>().Where(x => x.CompanyId == s.Scope.CompanyId &&
            x.ProjectId == s.Scope.ProjectId && x.SourceId == s.Requirement.SourceId &&
            x.RequirementId == s.Requirement.RequirementId);

    private async Task<DeliveryAssessment> AssessDeliveryAsync(TestScope s, CancellationToken ct)
    {
        var (jiraState, jira) = await ResolveCoverageJiraAsync(s, ct);
        var (githubState, github) = await ResolveCoverageGitHubAsync(s, ct);
        if (jiraState == "restricted" || !github.ReadActivity || !github.ReadCode)
            return new(null, ["fullEvidencePermissionsRequired"]);
        if (jiraState != "available" || jira is null || githubState != "available")
            return new(null, ["integrationsNotReady"]);

        var evidence = s.Requirement.EvidenceId;
        var blockers = new List<string>();
        var jiraLinks = await db.Set<RequirementJiraLink>().AsNoTracking().Where(l =>
            l.CompanyId == s.Scope.CompanyId && l.ProjectId == s.Scope.ProjectId &&
            l.SourceId == s.Requirement.SourceId && l.RequirementId == s.Requirement.RequirementId &&
            l.EvidenceId == evidence)
            .OrderBy(l => l.Id).Take(DeliveryEvidenceLimit + 1).ToListAsync(ct);
        var defectLinks = await db.Set<RequirementDefectLink>().AsNoTracking().Where(l =>
            l.CompanyId == s.Scope.CompanyId && l.ProjectId == s.Scope.ProjectId &&
            l.SourceId == s.Requirement.SourceId && l.RequirementId == s.Requirement.RequirementId &&
            l.EvidenceId == evidence)
            .OrderBy(l => l.Id).Take(DeliveryEvidenceLimit + 1).ToListAsync(ct);
        var ghLinks = await GitHubLinks(github).AsNoTracking().Where(l => l.EvidenceId == evidence)
            .OrderBy(l => l.Id).Take(DeliveryEvidenceLimit + 1).ToListAsync(ct);
        var cases = await TestCases(s).AsNoTracking().Where(t => t.EvidenceId == evidence)
            .OrderBy(t => t.Id).Take(DeliveryEvidenceLimit + 1).ToListAsync(ct);
        if (jiraLinks.Count > DeliveryEvidenceLimit || defectLinks.Count > DeliveryEvidenceLimit ||
            ghLinks.Count > DeliveryEvidenceLimit || cases.Count > DeliveryEvidenceLimit)
            return new(null, ["evidenceLimitExceeded"]);

        var jiraIds = jiraLinks.Select(l => l.JiraIssueId).Concat(defectLinks.Select(l => l.JiraIssueId))
            .Distinct().ToArray();
        var issues = await Issues(jira).Where(i => jiraIds.Contains(i.Id))
            .Select(i => new { i.Id, i.ExternalId, i.IssueType, i.StatusCategory, i.SourceUpdatedAt })
            .OrderBy(i => i.Id).ToListAsync(ct);
        var byIssue = issues.ToDictionary(i => i.Id);
        if (jiraLinks.Any(l => l.ConnectionId != jira.ConnectionId || !byIssue.TryGetValue(l.JiraIssueId, out var i) || i.ExternalId != l.IssueExternalId) ||
            defectLinks.Any(l => l.ConnectionId != jira.ConnectionId || !byIssue.TryGetValue(l.JiraIssueId, out var i) ||
                i.ExternalId != l.IssueExternalId || !string.Equals(i.IssueType, "bug", StringComparison.OrdinalIgnoreCase)))
            blockers.Add("jiraEvidenceUnavailable");
        if (!jiraLinks.Any(l => byIssue.TryGetValue(l.JiraIssueId, out var i) &&
            i.ExternalId == l.IssueExternalId && !string.IsNullOrWhiteSpace(i.IssueType) &&
            !string.Equals(i.IssueType, "bug", StringComparison.OrdinalIgnoreCase)))
            blockers.Add("noLinkedWorkItems");
        if (issues.Any(i => string.IsNullOrWhiteSpace(i.IssueType) || i.StatusCategory != "done"))
            blockers.Add("jiraItemsNotDoneOrUnknown");

        var ghRows = await (from l in GitHubLinks(github).AsNoTracking().Where(l => l.EvidenceId == evidence)
                            join g in GitHubItems(github) on new { l.BindingId, l.RepositoryId, l.Kind, l.EntityId }
                                equals new { BindingId = g.Binding.Id, g.Binding.RepositoryId, g.Item.Kind, g.Item.EntityId }
                            select new { l.Id, l.BindingId, l.RepositoryId, l.Kind, l.EntityId,
                                Version = g.Item.SourceVersion, g.Item.PayloadJson })
            .OrderBy(x => x.Id).Take(DeliveryEvidenceLimit + 1).ToListAsync(ct);
        if (ghRows.Count > DeliveryEvidenceLimit)
            return new(null, ["evidenceLimitExceeded"]);
        var byGh = ghRows.ToDictionary(x => x.Id);
        // Older confirmations for the same item may coexist with a reconfirmation.
        // Require one current confirmation for every currently linked item.
        var confirmed = ghLinks.Where(l => byGh.TryGetValue(l.Id, out var g) &&
            l.GitHubSourceVersion == g.Version).ToArray();
        if (ghLinks.Any(l => !confirmed.Any(c => c.BindingId == l.BindingId &&
            c.RepositoryId == l.RepositoryId && c.Kind == l.Kind && c.EntityId == l.EntityId)))
            blockers.Add("githubEvidenceNeedsReview");
        bool Merged(RequirementGitHubLink link)
        {
            try
            {
                using var json = JsonDocument.Parse(byGh[link.Id].PayloadJson);
                return json.RootElement.ValueKind == JsonValueKind.Object &&
                    json.RootElement.TryGetProperty("mergedAt", out var value) &&
                    value.ValueKind == JsonValueKind.String &&
                    DateTimeOffset.TryParse(value.GetString(), out _);
            }
            catch (JsonException) { return false; }
        }
        if (!confirmed.Any(l => l.Kind == "commit" || (l.Kind == "pull_request" && Merged(l))))
            blockers.Add("noConfirmedCommitOrMergedPullRequest");
        if (confirmed.Any(l => l.Kind == "pull_request" && !Merged(l)))
            blockers.Add("linkedPullRequestsNotMerged");

        var caseIds = cases.Select(t => t.Id).ToArray();
        var latest = await db.Set<RequirementTestExecution>().AsNoTracking()
            .Where(x => caseIds.Contains(x.TestCaseId) && !db.Set<RequirementTestExecution>()
                .Any(y => y.TestCaseId == x.TestCaseId && y.Sequence > x.Sequence))
            .Select(x => new { x.Id, x.TestCaseId, x.Sequence, x.Outcome })
            .OrderBy(x => x.TestCaseId).ToListAsync(ct);
        var byTest = latest.ToDictionary(x => x.TestCaseId);
        if (cases.Count == 0) blockers.Add("noCurrentTestCases");
        else if (cases.Any(t => !byTest.TryGetValue(t.Id, out var run) || run.Outcome != "passed"))
            blockers.Add("testsNotAllReportedPassed");

        var defectExecutions = defectLinks.Select(l => l.TestExecutionId).OfType<Guid>().Distinct().ToArray();
        var defectTests = await ReadDefectTestsAsync(jira, defectExecutions, ct);
        // All explicitly linked defects need a later reported pass for the same
        // current test case. Jira closure alone does not qualify.
        if (defectLinks.Any(l => l.TestExecutionId is not Guid id ||
            !defectTests.TryGetValue(id, out var test) || test.Test.EvidenceId != evidence ||
            test.Latest is null || test.Latest.Sequence <= test.Failed.Sequence || test.Latest.Outcome != "passed"))
            blockers.Add("defectRetestRequired");
        // A bug linked through the generic Jira API must not bypass retesting.
        if (issues.Any(i => string.Equals(i.IssueType, "bug", StringComparison.OrdinalIgnoreCase) &&
            !defectLinks.Any(l => l.JiraIssueId == i.Id && l.IssueExternalId == i.ExternalId)))
            blockers.Add("defectEvidenceRequired");

        // Prior-revision rows remain historical. Only current exact evidence and
        // its identities, revisions and latest execution IDs form this snapshot.
        var fingerprint = Convert.ToHexString(SHA256.HashData(JsonSerializer.SerializeToUtf8Bytes(new
        {
            Policy = "manual-delivery-v1", s.Scope.CompanyId, s.Scope.ProjectId,
            s.Requirement.SourceId, s.Requirement.RequirementId, EvidenceId = evidence,
            jira.ConnectionId, jira.JiraProjectExternalId,
            JiraLinks = jiraLinks.Select(l => new { l.Id, l.CreatedAtUtc }),
            Defects = defectLinks.Select(l => new { l.Id, l.CreatedAtUtc, l.TestExecutionId }),
            Issues = issues,
            GitHubLinks = ghLinks.Select(l => new { l.Id, l.CreatedAtUtc }),
            GitHubItems = ghRows.Select(x => new { x.Id, x.BindingId, x.RepositoryId, x.Kind, x.EntityId, x.Version }),
            Cases = cases.Select(t => t.Id), LatestExecutions = latest
        })));
        return new(fingerprint, blockers);
    }

    private static RequirementDeliveryDTO DeliveryDTO(TestScope s, DeliveryAssessment assessment,
        RequirementDeliveryDecision? latest)
    {
        var r = s.Requirement;
        if (assessment.Blockers.Contains("fullEvidencePermissionsRequired"))
            return new(r.RequirementId, r.EvidenceId, r.SourceVersion, "restricted", null, assessment.Blockers, null);
        var matching = latest is not null && latest.EvidenceId == r.EvidenceId &&
            assessment.Fingerprint is not null && latest.Fingerprint == assessment.Fingerprint;
        var state = latest?.Decision == "accepted"
            ? matching && assessment.Blockers.Count == 0 ? "acceptedByReviewer" : "needsReview"
            : assessment.Blockers.Count > 0 ? "blocked"
            : latest?.Decision == "withdrawn" && latest.EvidenceId == r.EvidenceId ? "withdrawn" : "readyForReview";
        var decision = latest is null ? null : new RequirementDeliveryDecisionDTO(latest.Id,
            latest.EvidenceId, latest.SourceVersion, latest.Sequence, latest.Decision, latest.Note,
            latest.ReviewedAtUtc, s.Scope.ReadEmployees ? latest.ReviewedByEmployeeId : null);
        return new(r.RequirementId, r.EvidenceId, r.SourceVersion, state, assessment.Fingerprint,
            assessment.Blockers, decision);
    }

    public async Task<RequirementDeliveryDTO> ReadDeliveryAsync(string projectId, Guid requirementId, CancellationToken ct)
    {
        await using var tx = await db.Database.BeginTransactionAsync(IsolationLevel.Serializable, ct);
        var s = await ReadTestScopeAsync(projectId, requirementId, false, ct);
        var assessment = await AssessDeliveryAsync(s, ct);
        var latest = await DeliveryDecisions(s).AsNoTracking().OrderByDescending(x => x.Sequence).FirstOrDefaultAsync(ct);
        var result = DeliveryDTO(s, assessment, latest);
        await tx.CommitAsync(ct);
        return result;
    }

    public async Task<RequirementDeliveryDTO> DecideDeliveryAsync(string projectId, Guid requirementId,
        RequirementDeliveryDecisionRequest request, CancellationToken ct)
    {
        if (request.RequestId == Guid.Empty || request.Decision is not ("accepted" or "withdrawn"))
            throw new RequestFailureException(400, "Invalid delivery decision.");
        var note = TestText(request.Note, 2000);
        await using var tx = await db.Database.BeginTransactionAsync(IsolationLevel.Serializable, ct);
        var s = await ReadTestScopeAsync(projectId, requirementId, true, ct);
        RequireTestRevision(s, request.ExpectedEvidenceId);
        var assessment = await AssessDeliveryAsync(s, ct);
        if (assessment.Blockers.Contains("fullEvidencePermissionsRequired"))
            throw new RequestFailureException(403, "Full evidence permissions are required.");
        var latest = await DeliveryDecisions(s).OrderByDescending(x => x.Sequence).FirstOrDefaultAsync(ct);
        var existing = await db.Set<RequirementDeliveryDecision>().AsNoTracking()
            .SingleOrDefaultAsync(x => x.Id == request.RequestId, ct);
        if (existing is not null)
        {
            if (existing.CompanyId != s.Scope.CompanyId || existing.ProjectId != s.Scope.ProjectId ||
                existing.SourceId != s.Requirement.SourceId || existing.RequirementId != requirementId ||
                existing.EvidenceId != s.Requirement.EvidenceId || existing.Decision != request.Decision ||
                existing.Note != note || existing.ReviewedByEmployeeId != employee.EmployeeId ||
                (request.Decision == "accepted" && existing.Fingerprint != request.ExpectedFingerprint))
                throw new RequestFailureException(409, "Request ID already used.");
            var result = DeliveryDTO(s, assessment, latest);
            await tx.CommitAsync(ct);
            return result;
        }
        if (latest?.Id != request.ExpectedDecisionId)
            throw new RequestFailureException(409, "Delivery decision changed. Refresh and review.");
        if (request.Decision == "accepted" && (assessment.Blockers.Count != 0 ||
            assessment.Fingerprint is null || assessment.Fingerprint != request.ExpectedFingerprint))
            throw new RequestFailureException(409, "Delivery evidence is incomplete or changed. Refresh and review.");
        if (request.Decision == "withdrawn" && latest?.Decision != "accepted")
            throw new RequestFailureException(409, "There is no acceptance to withdraw.");
        if (latest?.Sequence == int.MaxValue)
            throw new RequestFailureException(409, "Delivery decision sequence exhausted.");

        var item = new RequirementDeliveryDecision
        {
            Id = request.RequestId, CompanyId = s.Scope.CompanyId, ProjectId = s.Scope.ProjectId,
            SourceId = s.Requirement.SourceId, RequirementId = requirementId, EvidenceId = s.Requirement.EvidenceId,
            SourceVersion = s.Requirement.SourceVersion, Sequence = (latest?.Sequence ?? 0) + 1,
            Decision = request.Decision, Fingerprint = assessment.Fingerprint ?? "", Note = note,
            ReviewedByEmployeeId = employee.EmployeeId, ReviewedAtUtc = DateTime.UtcNow
        };
        db.Set<RequirementDeliveryDecision>().Add(item);
        AuthorizationAudit.StageDelta(db, s.Scope.CompanyId, employee.EmployeeId,
            "Traceability.DeliveryDecisionRecorded", "Requirement", requirementId.ToString(), [], [item.Id.ToString()]);
        await db.SaveChangesAsync(ct);
        await tx.CommitAsync(ct);
        return DeliveryDTO(s, assessment, item);
    }
}
