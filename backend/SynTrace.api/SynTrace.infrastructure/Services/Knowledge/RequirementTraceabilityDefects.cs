using System.Data;
using System.Security.Cryptography;
using System.Text.Json;
using Microsoft.EntityFrameworkCore;
using SynTrace.Application.DTOs.Requests;
using SynTrace.Application.DTOs.Responses;
using SynTrace.Application.Exceptions;
using SynTrace.Domain.Entities;
using SynTrace.Domain.Entities.Knowledge;
using SynTrace.Infrastructure.Services.Authorization;

namespace SynTrace.Infrastructure.Services.Knowledge;

public sealed partial class RequirementTraceabilityReadService
{
    private IQueryable<RequirementDefectLink> DefectLinks(JiraLinkScope s) =>
        db.Set<RequirementDefectLink>().Where(l => l.CompanyId == s.Scope.CompanyId &&
            l.ProjectId == s.Scope.ProjectId && l.SourceId == s.Requirement.SourceId &&
            l.RequirementId == s.Requirement.RequirementId && l.ConnectionId == s.ConnectionId);

    // Match the existing Bugs API classification. Custom/localized types are not guessed.
    private IQueryable<JiraIssue> DefectIssues(JiraLinkScope s) =>
        Issues(s).Where(i => i.IssueType != null && i.IssueType.ToLower() == "bug");

    private async Task<Dictionary<Guid, DefectTestContext>> ReadDefectTestsAsync(JiraLinkScope s,
        Guid[] executionIds, CancellationToken ct)
    {
        if (executionIds.Length == 0) return new();
        var tests = TestCases(new TestScope(s.Scope, s.Requirement)).AsNoTracking();
        var matched = await (from execution in db.Set<RequirementTestExecution>().AsNoTracking()
                             join test in tests on execution.TestCaseId equals test.Id
                             where executionIds.Contains(execution.Id) && execution.Outcome == "failed"
                             select new { Execution = execution, Test = test }).ToListAsync(ct);
        var ids = matched.Select(x => x.Test.Id).Distinct().ToArray();
        var latest = await db.Set<RequirementTestExecution>().AsNoTracking()
            .Where(x => ids.Contains(x.TestCaseId) && !db.Set<RequirementTestExecution>()
                .Any(y => y.TestCaseId == x.TestCaseId && y.Sequence > x.Sequence))
            .ToDictionaryAsync(x => x.TestCaseId, ct);
        return matched.ToDictionary(x => x.Execution.Id,
            x => new DefectTestContext(x.Test, x.Execution, latest.GetValueOrDefault(x.Test.Id)));
    }

    private sealed record DefectTestContext(RequirementTestCase Test, RequirementTestExecution Failed,
        RequirementTestExecution? Latest);

    private static RequirementDefectDTO DefectDTO(RequirementDefectLink l, JiraIssue i,
        JiraLinkScope s, DefectTestContext? test)
    {
        var current = l.EvidenceId == s.Requirement.EvidenceId;
        var defectState = i.StatusCategory switch
        {
            "new" or "indeterminate" => "open",
            "done" => "closedInJira",
            _ => "unknown"
        };
        // A later manual pass is reported, not proof the exact fix was verified.
        var retest = !current ? "needsReview" : l.TestExecutionId is null ? "notLinked" :
            test is null || test.Test.EvidenceId != l.EvidenceId ? "unavailable" :
            test.Latest is null || test.Latest.Sequence <= test.Failed.Sequence ? "pending" :
            test.Latest.Outcome switch
            {
                "passed" => "reportedPassed",
                "failed" => "reportedFailed",
                "blocked" => "blocked",
                _ => "unknown"
            };
        return new(l.Id, l.RequirementId, l.EvidenceId, l.SourceVersion, i.Key, i.Summary,
            i.Priority, i.Status, i.StatusCategory, defectState, current ? "confirmed" : "needsReview",
            test?.Failed.Id, test?.Test.Id, test?.Latest?.Outcome, retest,
            l.CreatedAtUtc, s.Scope.ReadEmployees ? l.CreatedByEmployeeId : null);
    }

    public async Task<RequirementDefectsPageDTO> ListDefectsAsync(string projectId, Guid requirementId,
        int offset, int limit, CancellationToken ct)
    {
        CheckTestPagination(offset, limit);
        await using var tx = await db.Database.BeginTransactionAsync(IsolationLevel.Serializable, ct);
        var s = await ReadJiraLinkScopeAsync(projectId, requirementId, false, ct);
        var query = from l in DefectLinks(s).AsNoTracking()
                    join i in DefectIssues(s) on new { Id = l.JiraIssueId, ExternalId = l.IssueExternalId }
                        equals new { i.Id, i.ExternalId }
                    select new { Link = l, Issue = i };
        var total = await query.CountAsync(ct);
        var rows = await query.OrderByDescending(r => r.Link.CreatedAtUtc).ThenBy(r => r.Link.Id)
            .Skip(offset).Take(limit).ToListAsync(ct);
        var tests = await ReadDefectTestsAsync(s, rows.Select(r => r.Link.TestExecutionId)
            .OfType<Guid>().Distinct().ToArray(), ct);
        var items = rows.Select(r => DefectDTO(r.Link, r.Issue, s,
            r.Link.TestExecutionId is Guid id ? tests.GetValueOrDefault(id) : null)).ToArray();
        await tx.CommitAsync(ct);
        return new(items, offset, limit, total, TestNext(offset, items.Length, total));
    }

    public async Task<RequirementDefectDTO> LinkDefectAsync(string projectId, Guid requirementId,
        LinkRequirementDefectRequest request, CancellationToken ct)
    {
        if (request.ExpectedEvidenceId == Guid.Empty || request.TestExecutionId == Guid.Empty ||
            string.IsNullOrWhiteSpace(request.IssueKey) || request.IssueKey.Length > 64 ||
            request.IssueKey.Any(char.IsControl))
            throw new RequestFailureException(400, "Invalid defect key or evidence ID.");
        await using var tx = await db.Database.BeginTransactionAsync(IsolationLevel.Serializable, ct);
        var s = await ReadJiraLinkScopeAsync(projectId, requirementId, true, ct);
        if (s.Requirement.EvidenceId != request.ExpectedEvidenceId)
            throw new RequestFailureException(409, "The published requirement changed. Refresh and review.");
        var key = request.IssueKey.Trim().ToUpperInvariant();
        var issue = await DefectIssues(s).SingleOrDefaultAsync(i => i.Key == key, ct)
            ?? throw new RequestFailureException(404, "Jira bug not found in this mapped project.");
        DefectTestContext? test = null;
        if (request.TestExecutionId is Guid executionId)
        {
            var tests = await ReadDefectTestsAsync(s, [executionId], ct);
            if (!tests.TryGetValue(executionId, out test) || test.Test.EvidenceId != s.Requirement.EvidenceId)
                throw new RequestFailureException(404, "Failed execution not found for this requirement revision.");
        }
        var id = Convert.ToHexString(SHA256.HashData(JsonSerializer.SerializeToUtf8Bytes(new
        {
            s.Scope.CompanyId, s.Scope.ProjectId, s.Requirement.SourceId, requirementId,
            s.Requirement.EvidenceId, s.ConnectionId, issue.Id, issue.ExternalId, request.TestExecutionId
        })));
        var existing = await DefectLinks(s).SingleOrDefaultAsync(l => l.Id == id, ct);
        if (existing is not null)
        {
            await tx.CommitAsync(ct);
            return DefectDTO(existing, issue, s, test);
        }
        var link = new RequirementDefectLink
        {
            Id = id, CompanyId = s.Scope.CompanyId, ProjectId = s.Scope.ProjectId,
            SourceId = s.Requirement.SourceId, RequirementId = requirementId,
            EvidenceId = s.Requirement.EvidenceId, SourceVersion = s.Requirement.SourceVersion,
            ConnectionId = s.ConnectionId, JiraIssueId = issue.Id, IssueExternalId = issue.ExternalId,
            TestExecutionId = request.TestExecutionId, CreatedByEmployeeId = employee.EmployeeId,
            CreatedAtUtc = DateTime.UtcNow
        };
        db.Set<RequirementDefectLink>().Add(link);
        AuthorizationAudit.StageDelta(db, s.Scope.CompanyId, employee.EmployeeId,
            "Traceability.DefectLinked", "Requirement", requirementId.ToString(), [], [id]);
        await db.SaveChangesAsync(ct);
        await tx.CommitAsync(ct);
        return DefectDTO(link, issue, s, test);
    }

    public async Task UnlinkDefectAsync(string projectId, Guid requirementId, string linkId,
        Guid expectedEvidenceId, CancellationToken ct)
    {
        if (linkId.Length != 64 || !linkId.All(Uri.IsHexDigit) || expectedEvidenceId == Guid.Empty)
            throw new RequestFailureException(400, "Invalid link or evidence ID.");
        await using var tx = await db.Database.BeginTransactionAsync(IsolationLevel.Serializable, ct);
        var s = await ReadJiraLinkScopeAsync(projectId, requirementId, true, ct);
        if (s.Requirement.EvidenceId != expectedEvidenceId)
            throw new RequestFailureException(409, "The published requirement changed. Refresh and retry.");
        // Removal is allowed after a type change if the issue is still authorized.
        var link = await DefectLinks(s).SingleOrDefaultAsync(l => l.Id == linkId &&
            Issues(s).Any(i => i.Id == l.JiraIssueId && i.ExternalId == l.IssueExternalId), ct);
        if (link is null) throw new RequestFailureException(404, "Defect link not found.");
        db.Set<RequirementDefectLink>().Remove(link);
        AuthorizationAudit.StageDelta(db, s.Scope.CompanyId, employee.EmployeeId,
            "Traceability.DefectUnlinked", "Requirement", requirementId.ToString(), [link.Id], []);
        await db.SaveChangesAsync(ct);
        await tx.CommitAsync(ct);
    }
}
