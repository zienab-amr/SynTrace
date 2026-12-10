using System.Data;
using Microsoft.EntityFrameworkCore;
using SynTrace.Application.Contracts.Authorization;
using SynTrace.Application.Contracts.Meetings;
using SynTrace.Application.DTOs.Requests;
using SynTrace.Application.DTOs.Responses;
using SynTrace.Application.Exceptions;
using SynTrace.Domain.Entities.Knowledge;
using SynTrace.Infrastructure.Services.Authorization;

namespace SynTrace.Infrastructure.Services.Knowledge;

public sealed partial class RequirementTraceabilityReadService
{
    private sealed record TestScope(Scope Scope, TraceableRequirementDTO Requirement);

    private async Task<TestScope> ReadTestScopeAsync(string projectId, Guid requirementId,
        bool write, CancellationToken ct)
    {
        if (requirementId == Guid.Empty)
            throw new RequestFailureException(400, "A valid requirement ID is required.");
        var scope = await ReadScopeAsync(projectId, null, ct);
        if (write && !scope.EditRequirements)
            throw new RequestFailureException(403, "Requirement edit and approval permissions are required.");
        var requirement = await Visible(scope).SingleOrDefaultAsync(r => r.RequirementId == requirementId, ct)
            ?? throw new RequestFailureException(404, "Published requirement not found.");
        if (write && requirement.SourceKind == KnowledgeSourceKind.MeetingNotes)
        {
            var grants = await permissions.LoadAsync(scope.CompanyId, employee.EmployeeId, ct);
            if (grants is null || !grants.Allows(MeetingPermission.Edit) ||
                !MeetingOperationPolicy.CanReview(grants.Permissions))
                throw new RequestFailureException(403, "Meeting review permission is required.");
        }
        return new(scope, requirement);
    }

    private IQueryable<RequirementTestCase> TestCases(TestScope s) =>
        db.Set<RequirementTestCase>().Where(x => x.CompanyId == s.Scope.CompanyId &&
            x.ProjectId == s.Scope.ProjectId && x.SourceId == s.Requirement.SourceId &&
            x.RequirementId == s.Requirement.RequirementId);

    private IQueryable<RequirementTestExecution> Executions(Guid testCaseId) =>
        db.Set<RequirementTestExecution>().Where(x => x.TestCaseId == testCaseId);

    private static RequirementTestExecutionDTO ExecutionDTO(RequirementTestExecution x, TestScope s) =>
        new(x.Id, x.TestCaseId, x.Sequence, x.Outcome, x.ObservedResult, x.EvidenceNote,
            x.RecordedAtUtc, s.Scope.ReadEmployees ? x.RecordedByEmployeeId : null);

    private static RequirementTestCaseDTO TestCaseDTO(RequirementTestCase x, TestScope s,
        RequirementTestExecution? latest) =>
        new(x.Id, x.RequirementId, x.EvidenceId, x.SourceVersion, x.Title, x.Steps, x.ExpectedResult,
            x.EvidenceId == s.Requirement.EvidenceId ? "current" : "needsReview",
            x.CreatedAtUtc, s.Scope.ReadEmployees ? x.CreatedByEmployeeId : null,
            latest is null ? null : ExecutionDTO(latest, s));

    private static void CheckTestPagination(int offset, int limit)
    {
        if (offset < 0 || offset > int.MaxValue - 100 || limit is < 1 or > 100)
            throw new RequestFailureException(400, "Invalid pagination.");
    }

    private static int? TestNext(int offset, int count, int total) =>
        count > 0 && offset + count < total ? offset + count : null;

    private static string TestText(string? value, int max)
    {
        if (string.IsNullOrWhiteSpace(value) || value.Length > max || value.Contains('\0'))
            throw new RequestFailureException(400, "Invalid test evidence text.");
        return value.Trim();
    }

    private static void RequireTestRevision(TestScope s, Guid expected)
    {
        if (expected == Guid.Empty)
            throw new RequestFailureException(400, "An expected evidence ID is required.");
        if (expected != s.Requirement.EvidenceId)
            throw new RequestFailureException(409, "The published requirement changed. Refresh and review.");
    }

    public async Task<RequirementTestCasesPageDTO> ListTestCasesAsync(string projectId, Guid requirementId,
        int offset, int limit, CancellationToken ct)
    {
        CheckTestPagination(offset, limit);
        await using var tx = await db.Database.BeginTransactionAsync(IsolationLevel.Serializable, ct);
        var s = await ReadTestScopeAsync(projectId, requirementId, false, ct);
        var query = TestCases(s).AsNoTracking();
        var total = await query.CountAsync(ct);
        var cases = await query.OrderByDescending(x => x.CreatedAtUtc).ThenBy(x => x.Id)
            .Skip(offset).Take(limit).ToListAsync(ct);
        var ids = cases.Select(x => x.Id).ToArray();
        var latest = await db.Set<RequirementTestExecution>().AsNoTracking()
            .Where(x => ids.Contains(x.TestCaseId) &&
                !db.Set<RequirementTestExecution>().Any(y => y.TestCaseId == x.TestCaseId && y.Sequence > x.Sequence))
            .ToDictionaryAsync(x => x.TestCaseId, ct);
        var items = cases.Select(x => TestCaseDTO(x, s, latest.GetValueOrDefault(x.Id))).ToArray();
        await tx.CommitAsync(ct);
        return new(items, offset, limit, total, TestNext(offset, items.Length, total));
    }

    public async Task<RequirementTestCaseDTO> CreateTestCaseAsync(string projectId, Guid requirementId,
        CreateRequirementTestCaseRequest request, CancellationToken ct)
    {
        if (request.RequestId == Guid.Empty)
            throw new RequestFailureException(400, "A request ID is required.");
        var title = TestText(request.Title, 200);
        var steps = TestText(request.Steps, 4000);
        var expected = TestText(request.ExpectedResult, 2000);
        await using var tx = await db.Database.BeginTransactionAsync(IsolationLevel.Serializable, ct);
        var s = await ReadTestScopeAsync(projectId, requirementId, true, ct);
        RequireTestRevision(s, request.ExpectedEvidenceId);
        var existing = await db.Set<RequirementTestCase>().SingleOrDefaultAsync(x => x.Id == request.RequestId, ct);
        if (existing is not null)
        {
            if (existing.CompanyId != s.Scope.CompanyId || existing.ProjectId != s.Scope.ProjectId ||
                existing.SourceId != s.Requirement.SourceId || existing.RequirementId != requirementId ||
                existing.EvidenceId != s.Requirement.EvidenceId || existing.Title != title ||
                existing.Steps != steps || existing.ExpectedResult != expected ||
                existing.CreatedByEmployeeId != employee.EmployeeId)
                throw new RequestFailureException(409, "Request ID already used.");
            var latest = await Executions(existing.Id).AsNoTracking().OrderByDescending(x => x.Sequence)
                .FirstOrDefaultAsync(ct);
            await tx.CommitAsync(ct);
            return TestCaseDTO(existing, s, latest);
        }
        var item = new RequirementTestCase
        {
            Id = request.RequestId, CompanyId = s.Scope.CompanyId, ProjectId = s.Scope.ProjectId,
            SourceId = s.Requirement.SourceId, RequirementId = requirementId,
            EvidenceId = s.Requirement.EvidenceId, SourceVersion = s.Requirement.SourceVersion,
            Title = title, Steps = steps, ExpectedResult = expected,
            CreatedByEmployeeId = employee.EmployeeId, CreatedAtUtc = DateTime.UtcNow
        };
        db.Set<RequirementTestCase>().Add(item);
        AuthorizationAudit.StageDelta(db, s.Scope.CompanyId, employee.EmployeeId,
            "Traceability.TestCaseCreated", "Requirement", requirementId.ToString(), [], [item.Id.ToString()]);
        await db.SaveChangesAsync(ct);
        await tx.CommitAsync(ct);
        return TestCaseDTO(item, s, null);
    }

    public async Task<RequirementTestExecutionsPageDTO> ListTestExecutionsAsync(string projectId,
        Guid requirementId, Guid testCaseId, int offset, int limit, CancellationToken ct)
    {
        CheckTestPagination(offset, limit);
        await using var tx = await db.Database.BeginTransactionAsync(IsolationLevel.Serializable, ct);
        var s = await ReadTestScopeAsync(projectId, requirementId, false, ct);
        if (!await TestCases(s).AnyAsync(x => x.Id == testCaseId, ct))
            throw new RequestFailureException(404, "Test case not found.");
        var query = Executions(testCaseId).AsNoTracking();
        var total = await query.CountAsync(ct);
        var rows = await query.OrderByDescending(x => x.Sequence).Skip(offset).Take(limit).ToListAsync(ct);
        var items = rows.Select(x => ExecutionDTO(x, s)).ToArray();
        await tx.CommitAsync(ct);
        return new(items, offset, limit, total, TestNext(offset, items.Length, total));
    }

    public async Task<RequirementTestExecutionDTO> RecordTestExecutionAsync(string projectId,
        Guid requirementId, Guid testCaseId, RecordRequirementTestExecutionRequest request, CancellationToken ct)
    {
        if (request.RequestId == Guid.Empty || request.Outcome is not ("passed" or "failed" or "blocked"))
            throw new RequestFailureException(400, "A request ID and supported outcome are required.");
        var observed = TestText(request.ObservedResult, 2000);
        var note = TestText(request.EvidenceNote, 4000);
        await using var tx = await db.Database.BeginTransactionAsync(IsolationLevel.Serializable, ct);
        var s = await ReadTestScopeAsync(projectId, requirementId, true, ct);
        RequireTestRevision(s, request.ExpectedEvidenceId);
        var test = await TestCases(s).SingleOrDefaultAsync(x => x.Id == testCaseId, ct)
            ?? throw new RequestFailureException(404, "Test case not found.");
        if (test.EvidenceId != s.Requirement.EvidenceId)
            throw new RequestFailureException(409, "This test case belongs to an earlier requirement revision.");
        var existing = await db.Set<RequirementTestExecution>().SingleOrDefaultAsync(x => x.Id == request.RequestId, ct);
        if (existing is not null)
        {
            if (existing.TestCaseId != test.Id || existing.Outcome != request.Outcome ||
                existing.ObservedResult != observed || existing.EvidenceNote != note ||
                existing.RecordedByEmployeeId != employee.EmployeeId)
                throw new RequestFailureException(409, "Request ID already used.");
            await tx.CommitAsync(ct);
            return ExecutionDTO(existing, s);
        }
        var sequence = await Executions(test.Id).MaxAsync(x => (int?)x.Sequence, ct) ?? 0;
        if (sequence == int.MaxValue)
            throw new RequestFailureException(409, "Test execution sequence exhausted.");
        var item = new RequirementTestExecution
        {
            Id = request.RequestId, TestCaseId = test.Id, Sequence = sequence + 1,
            Outcome = request.Outcome, ObservedResult = observed, EvidenceNote = note,
            RecordedByEmployeeId = employee.EmployeeId, RecordedAtUtc = DateTime.UtcNow
        };
        db.Set<RequirementTestExecution>().Add(item);
        AuthorizationAudit.StageDelta(db, s.Scope.CompanyId, employee.EmployeeId,
            "Traceability.TestExecutionRecorded", "Requirement", requirementId.ToString(), [], [item.Id.ToString()]);
        await db.SaveChangesAsync(ct);
        await tx.CommitAsync(ct);
        return ExecutionDTO(item, s);
    }
}
