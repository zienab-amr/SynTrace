using System.ComponentModel.DataAnnotations;
using System.Data;
using System.Security.Cryptography;
using System.Text;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.Options;
using Microsoft.Data.SqlClient;
using SynTrace.Domain.Entities.Knowledge;
using SynTrace.Domain.Entities.GitHub;
using SynTrace.Domain.Enums;
using SynTrace.Domain.Enums.Jira;
using SynTrace.Infrastructure.Options;
using SynTrace.Infrastructure.Persistence.Context;

namespace SynTrace.Api.Controllers;

// Service-to-service replication only. These tenant-wide projections are NOT
// authorized assistant answers or public user DTOs. User-facing reads must
// separately enforce current employee, source and integration permissions.
[ApiController]
[AllowAnonymous]
[ResponseCache(NoStore = true, Location = ResponseCacheLocation.None)]
[Route("api/internal/traceability")]
public sealed class InternalTraceabilityController(SynTraceDbContext db,
    IOptions<AiServiceOptions> options) : ControllerBase
{
    private const int ContractVersion = 1;
    private static readonly string[] RecordKinds =
        ["versions", "jiraLinks", "githubLinks", "testCases", "testExecutions", "defectLinks", "deliveryDecisions"];

    // Machine-readable negotiation for the trusted worker. Identity keys are
    // HTTP property names; Neo4j can map them to its own property names.
    [HttpGet("contract")]
    public Task<IActionResult> Contract([FromQuery, Required, StringLength(450)] string companyId,
        CancellationToken ct) =>
        ReadAsync(companyId, null, (cursor, revision) => Task.FromResult<IActionResult>(Ok(new
        {
            contractVersion = ContractVersion, companyId, lifecycleRevision = revision,
            highWatermark = cursor, recordKinds = RecordKinds, maxPageSize = 100,
            cursorType = "int64", cursorScope = "company", invalidationMode = "authoritativeReplacement",
            requiresCompletePages = true, finalValidationRequired = true,
            requiresLifecycleRevisionForPinnedReads = true,
            currentAcceptance = "liveSqlEvaluationRequired",
            impactAndCoverage = "liveSqlEvaluationRequired",
            identities = new Dictionary<string, string[]>
            {
                ["requirements"] = ["companyId", "requirementId"],
                ["versions"] = ["companyId", "requirementId", "sourceId", "sourceVersion", "evidenceId"],
                ["jiraLinks"] = ["companyId", "linkId"],
                ["githubLinks"] = ["companyId", "linkId"],
                ["testCases"] = ["companyId", "testCaseId"],
                ["testExecutions"] = ["companyId", "executionId"],
                ["defectLinks"] = ["companyId", "linkId"],
                ["deliveryDecisions"] = ["companyId", "decisionId"]
            }
        })), ct);

    // A last SQL fence immediately before the worker's atomic Neo4j apply.
    // This is not a distributed transaction or a promise that future SQL
    // writes cannot occur. Subsequent changes must still be consumed.
    [HttpGet("snapshot/validate")]
    public Task<IActionResult> ValidateSnapshot([FromQuery, Required, StringLength(450)] string companyId,
        [FromQuery, Range(0, long.MaxValue)] long? snapshotCursor,
        [FromQuery, Required, StringLength(32)] string lifecycleRevision,
        CancellationToken ct) =>
        ReadAsync(companyId, snapshotCursor, (cursor, revision) =>
            Task.FromResult<IActionResult>(snapshotCursor is null
                ? BadRequest(new { code = "traceability_cursor_required" })
                : string.IsNullOrWhiteSpace(lifecycleRevision)
                    ? BadRequest(new { code = "traceability_lifecycle_revision_required" })
                    : Ok(new { contractVersion = ContractVersion, companyId,
                    lifecycleRevision = revision, snapshotCursor = cursor, valid = true })),
            ct, lifecycleRevision);

    // Integration availability must not be inferred from an empty collection.
    // This is project-level ingestion metadata, not an employee permission grant.
    [HttpGet("snapshot/availability")]
    public Task<IActionResult> Availability([FromQuery, Required, StringLength(450)] string companyId,
        [FromQuery, Required, StringLength(450)] string projectId,
        [FromQuery, Range(0, long.MaxValue)] long? snapshotCursor,
        [FromQuery, Required, StringLength(32)] string lifecycleRevision,
        CancellationToken ct) =>
        ReadAsync(companyId, snapshotCursor, async (cursor, revision) =>
        {
            if (snapshotCursor is null || !ValidId(projectId))
                return BadRequest(new { code = "invalid_traceability_scope_or_cursor" });
            if (string.IsNullOrWhiteSpace(lifecycleRevision))
                return BadRequest(new { code = "traceability_lifecycle_revision_required" });
            var project = await db.Projects.IgnoreQueryFilters().AsNoTracking()
                .Where(p => p.CompanyId == companyId && p.ProjectId == projectId)
                .Select(p => new { p.ProjectId, p.JiraProjectId }).SingleOrDefaultAsync(ct);
            if (project is null || project.ProjectId != projectId)
                return NotFound(new { code = "traceability_project_not_current" });
            var mapped = await db.JiraProjects.IgnoreQueryFilters().AsNoTracking()
                .Where(j => j.CompanyId == companyId && j.Id == project.JiraProjectId)
                .Select(j => new { j.ExternalId, j.Key }).SingleOrDefaultAsync(ct);
            var connection = await db.JiraConnections.AsNoTracking()
                .Where(c => c.CompanyId == companyId && c.status &&
                    c.JiraConnectionType == JiraConnectionType.Company)
                .Select(c => new { c.Id, c.CloudId, c.LastSyncedAt, c.SyncStatus }).SingleOrDefaultAsync(ct);
            var jiraState = mapped is null ? "notMapped" : connection is null ? "notConnected" :
                connection.LastSyncedAt is null ? "notSynchronized" :
                connection.SyncStatus == JiraSyncStatus.Completed ? "available" : "partial";

            var bindings = from b in db.Set<GitHubRepositoryBinding>().AsNoTracking()
                join c in db.Set<GitHubConnection>().AsNoTracking() on b.CompanyId equals c.CompanyId
                join sync in db.Set<GitHubRepositorySync>().AsNoTracking() on b.Id equals sync.BindingId
                where b.CompanyId == companyId && b.ProjectId == projectId && b.IsActive &&
                    c.IsActive && !c.IsSuspended && c.InstallationId == b.InstallationId && !sync.Revoked
                select new { sync.LastSuccessAtUtc, sync.CompletedVersion, sync.RequestedVersion, sync.LastFailure };
            var total = await bindings.CountAsync(ct);
            var synced = await bindings.CountAsync(b => b.LastSuccessAtUtc != null, ct);
            var ready = await bindings.CountAsync(b => b.LastSuccessAtUtc != null &&
                b.CompletedVersion >= b.RequestedVersion && b.LastFailure == null, ct);
            var githubState = total == 0 ? "unavailable" : synced == 0 ? "notSynchronized" :
                ready == total ? "available" : "partial";
            return Ok(new { contractVersion = ContractVersion, companyId, projectId,
                lifecycleRevision = revision, snapshotCursor = cursor,
                jira = new { state = jiraState, connectionId = connection?.Id,
                    cloudId = connection?.CloudId, projectExternalId = mapped?.ExternalId, projectKey = mapped?.Key },
                github = new { state = githubState, activeBindings = total, synchronizedBindings = synced,
                    readyBindings = ready } });
        }, ct, lifecycleRevision);

    [HttpGet("changes")]
    public Task<IActionResult> Changes([FromQuery, Required, StringLength(450)] string companyId,
        [FromQuery, Range(0, long.MaxValue)] long after = 0,
        [FromQuery, Range(1, 100)] int take = 50, CancellationToken ct = default) =>
        ReadAsync(companyId, null, async (cursor, lifecycleRevision) =>
        {
            if (after > cursor)
                return Conflict(new { code = "traceability_cursor_ahead", snapshotCursor = cursor });
            var items = await ChangesFor(companyId).Where(x => x.Id > after && x.Id <= cursor)
                .OrderBy(x => x.Id).Take(take + 1)
                .Select(x => new { cursor = x.Id, x.CompanyId, x.ProjectId, x.SourceId,
                    x.RequirementId, x.CreatedAtUtc }).ToListAsync(ct);
            var hasMore = items.Count > take;
            if (hasMore) items.RemoveAt(take);
            return Ok(new { contractVersion = ContractVersion, companyId, lifecycleRevision,
                items, nextCursor = items.Count == 0 ? after : items[^1].cursor,
                highWatermark = cursor, hasMore });
        }, ct);

    // Inventory is an authoritative, scoped set of currently published requirements.
    // Empty results are meaningful (including after removal or unmapping).
    [HttpGet("snapshot")]
    public Task<IActionResult> Snapshot([FromQuery, Required, StringLength(450)] string companyId,
        [FromQuery, StringLength(450)] string? projectId, [FromQuery] Guid? sourceId,
        [FromQuery] Guid? requirementId, [FromQuery, Range(0, long.MaxValue)] long? snapshotCursor,
        [FromQuery, Range(0, int.MaxValue - 100)] int offset = 0,
        [FromQuery, Range(1, 100)] int take = 30, CancellationToken ct = default,
        [FromQuery, StringLength(32)] string? expectedLifecycleRevision = null) =>
        ReadAsync(companyId, snapshotCursor, async (cursor, lifecycleRevision) =>
        {
            if ((offset > 0 && snapshotCursor is null) || !ValidScope(projectId, sourceId, requirementId))
                return BadRequest(new { code = "invalid_traceability_scope_or_pagination" });
            // A pinned cursor is valid only within its original company lifecycle.
            // First unpinned inventory reads return both values for subsequent pages.
            if (snapshotCursor.HasValue && string.IsNullOrWhiteSpace(expectedLifecycleRevision))
                return BadRequest(new { code = "traceability_lifecycle_revision_required" });
            var rows = Current(companyId);
            if (projectId is not null) rows = rows.Where(r => r.ProjectId == projectId);
            if (sourceId.HasValue) rows = rows.Where(r => r.SourceId == sourceId.Value);
            if (requirementId.HasValue) rows = rows.Where(r => r.RequirementId == requirementId.Value);
            var page = await PageAsync(rows.OrderBy(r => r.ProjectId).ThenBy(r => r.SourceId)
                .ThenBy(r => r.RequirementId).ThenBy(r => r.EvidenceId), offset, take, ct);
            return Ok(new { contractVersion = ContractVersion, companyId, lifecycleRevision,
                snapshotCursor = cursor, scope = new { projectId, sourceId, requirementId },
                page.items, offset, take, page.nextOffset });
        }, ct, expectedLifecycleRevision);

    // Each collection is independently bounded. Do not publish an incomplete
    // set as authoritative. Every page and collection uses the same cursor.
    [HttpGet("snapshot/records")]
    public Task<IActionResult> Records([FromQuery, Required, StringLength(450)] string companyId,
        [FromQuery, Required, StringLength(450)] string projectId,
        [FromQuery] Guid sourceId, [FromQuery] Guid requirementId,
        [FromQuery, Required, StringLength(32)] string kind,
        [FromQuery, Range(0, long.MaxValue)] long? snapshotCursor,
        [FromQuery, Range(0, int.MaxValue - 100)] int offset = 0,
        [FromQuery, Range(1, 100)] int take = 30, CancellationToken ct = default,
        [FromQuery, StringLength(32)] string? expectedLifecycleRevision = null) =>
        ReadAsync(companyId, snapshotCursor, async (cursor, lifecycleRevision) =>
        {
            if (snapshotCursor is null || !ValidScope(projectId, sourceId, requirementId))
                return BadRequest(new { code = "invalid_traceability_scope_or_cursor" });
            if (string.IsNullOrWhiteSpace(expectedLifecycleRevision))
                return BadRequest(new { code = "traceability_lifecycle_revision_required" });
            var current = await Current(companyId).SingleOrDefaultAsync(r =>
                r.ProjectId == projectId && r.SourceId == sourceId && r.RequirementId == requirementId, ct);
            if (current is null || current.ProjectId != projectId)
                return NotFound(new { code = "traceability_requirement_not_current" });
            var evidence = current.EvidenceId;
            var cases = db.Set<RequirementTestCase>().AsNoTracking().Where(x =>
                x.CompanyId == companyId && x.ProjectId == projectId && x.SourceId == sourceId &&
                x.RequirementId == requirementId);
            var executions = db.Set<RequirementTestExecution>().AsNoTracking();

            IActionResult Envelope<T>(IEnumerable<T> items, int? nextOffset) =>
                Ok(new { contractVersion = ContractVersion, companyId, lifecycleRevision,
                    snapshotCursor = cursor, projectId, sourceId, requirementId,
                    evidenceId = evidence, sourceVersion = current.SourceVersion,
                    kind, items, offset, take, nextOffset });

            async Task<IActionResult> Result<T>(IQueryable<T> query)
            {
                var page = await PageAsync(query, offset, take, ct);
                return Envelope(page.items, page.nextOffset);
            }

            switch (kind)
            {
                case "versions":
                    return await Result(Versions(companyId).Where(x => x.ProjectId == projectId &&
                        x.SourceId == sourceId && x.RequirementId == requirementId &&
                        x.SourceVersion <= current.SourceVersion)
                        .OrderBy(x => x.SourceVersion).ThenBy(x => x.EvidenceId));
                case "testCases":
                    return await Result(cases.OrderBy(x => x.Id).Select(x => new
                    {
                        testCaseId = x.Id, x.RequirementId, x.SourceId, x.EvidenceId, x.SourceVersion,
                        x.Title, x.CreatedAtUtc, state = x.EvidenceId == evidence ? "current" : "needsReview"
                    }));
                case "testExecutions":
                    return await Result(from e in executions join t in cases on e.TestCaseId equals t.Id
                        orderby e.TestCaseId, e.Sequence, e.Id
                        select new { executionId = e.Id, e.TestCaseId, t.RequirementId, t.SourceId,
                            t.EvidenceId, t.SourceVersion, e.Sequence, e.Outcome, e.RecordedAtUtc,
                            evidenceType = "manualReported",
                            isLatest = !executions.Any(x => x.TestCaseId == e.TestCaseId && x.Sequence > e.Sequence),
                            isCurrentRevision = t.EvidenceId == evidence });
                case "deliveryDecisions":
                    // Never emit an acceptedByReviewer verdict from stored metadata.
                    // Current acceptance needs a live fingerprint check with user permissions.
                    var decisions = db.Set<RequirementDeliveryDecision>().AsNoTracking().Where(x =>
                        x.CompanyId == companyId && x.ProjectId == projectId &&
                        x.SourceId == sourceId && x.RequirementId == requirementId);
                    return await Result(decisions.OrderBy(x => x.Sequence).Select(x => new
                    {
                        decisionId = x.Id, x.RequirementId, x.SourceId, x.EvidenceId, x.SourceVersion,
                        x.Sequence, x.Decision, x.ReviewedAtUtc,
                        recordedFingerprint = x.Fingerprint, verificationType = "manualReviewerAttestation",
                        evaluationState = "notEvaluated", matchesCurrentRequirementRevision = x.EvidenceId == evidence,
                        isLatest = !decisions.Any(y => y.Sequence > x.Sequence)
                    }));
                case "githubLinks":
                    var github = from b in db.Set<GitHubRepositoryBinding>().AsNoTracking()
                        join c in db.Set<GitHubConnection>().AsNoTracking() on b.CompanyId equals c.CompanyId
                        join sync in db.Set<GitHubRepositorySync>().AsNoTracking() on b.Id equals sync.BindingId
                        join item in db.Set<GitHubSyncedItem>().AsNoTracking() on b.Id equals item.BindingId
                        where b.CompanyId == companyId && b.ProjectId == projectId && b.IsActive &&
                            c.IsActive && !c.IsSuspended && c.InstallationId == b.InstallationId &&
                            !sync.Revoked && sync.LastSuccessAtUtc != null &&
                            (item.Kind == "commit" || item.Kind == "pull_request" || item.Kind == "file")
                        select new { b.Id, b.RepositoryId, item.Kind, item.EntityId, item.SourceVersion,
                            b.FullName, sync.CompletedVersion, sync.RequestedVersion, sync.LastFailure };
                    var ghLinks = db.Set<RequirementGitHubLink>().AsNoTracking().Where(x =>
                        x.CompanyId == companyId && x.ProjectId == projectId && x.SourceId == sourceId &&
                        x.RequirementId == requirementId);
                    return await Result(from l in ghLinks join g in github
                        on new { l.BindingId, l.RepositoryId, l.Kind, l.EntityId }
                        equals new { BindingId = g.Id, g.RepositoryId, g.Kind, g.EntityId }
                        orderby l.Id
                        select new { linkId = l.Id, l.RequirementId, l.SourceId, l.EvidenceId, l.SourceVersion,
                            l.BindingId, l.RepositoryId, repository = g.FullName, l.Kind, l.EntityId,
                            confirmedGitHubSourceVersion = l.GitHubSourceVersion,
                            currentGitHubSourceVersion = g.SourceVersion, l.CreatedAtUtc,
                            state = l.EvidenceId == evidence && l.GitHubSourceVersion == g.SourceVersion
                                ? "confirmed" : "needsReview",
                            syncState = g.CompletedVersion < g.RequestedVersion || g.LastFailure != null
                                ? "partial" : "available" });
                case "jiraLinks":
                case "defectLinks":
                    var jira = from p in db.Projects.IgnoreQueryFilters().AsNoTracking()
                        join j in db.JiraProjects.IgnoreQueryFilters().AsNoTracking() on p.JiraProjectId equals j.Id
                        join c in db.JiraConnections.AsNoTracking() on p.CompanyId equals c.CompanyId
                        join i in db.JiraIssues.IgnoreQueryFilters().AsNoTracking()
                            on new { j.CompanyId, ProjectExternalId = j.ExternalId }
                            equals new { i.CompanyId, i.ProjectExternalId }
                        where p.CompanyId == companyId && p.ProjectId == projectId && j.CompanyId == companyId &&
                            c.status && c.JiraConnectionType == JiraConnectionType.Company && c.LastSyncedAt != null
                        select new { i.Id, i.ExternalId, i.Key, i.IssueType, i.StatusCategory,
                            i.Status, i.SourceUpdatedAt, c.CloudId, ConnectionId = c.Id, c.SyncStatus };
                    if (kind == "jiraLinks")
                    {
                        var links = db.Set<RequirementJiraLink>().AsNoTracking().Where(x =>
                            x.CompanyId == companyId && x.ProjectId == projectId && x.SourceId == sourceId &&
                            x.RequirementId == requirementId);
                        return await Result(from l in links join i in jira
                            on new { l.ConnectionId, Id = l.JiraIssueId, ExternalId = l.IssueExternalId }
                            equals new { i.ConnectionId, i.Id, i.ExternalId }
                            orderby l.Id
                            select new { linkId = l.Id, l.RequirementId, l.SourceId, l.EvidenceId, l.SourceVersion,
                                l.ConnectionId, jiraCloudId = i.CloudId, l.JiraIssueId, l.IssueExternalId,
                                issueKey = i.Key, i.IssueType, i.Status, i.StatusCategory, i.SourceUpdatedAt,
                                l.CreatedAtUtc, state = l.EvidenceId == evidence ? "confirmed" : "needsReview",
                                syncState = i.SyncStatus == JiraSyncStatus.Completed ? "available" : "partial" });
                    }
                    var defects = db.Set<RequirementDefectLink>().AsNoTracking().Where(x =>
                        x.CompanyId == companyId && x.ProjectId == projectId && x.SourceId == sourceId &&
                        x.RequirementId == requirementId);
                    var defectPage = await PageAsync(from l in defects join i in jira.Where(x =>
                            x.IssueType != null && x.IssueType.ToLower() == "bug")
                        on new { l.ConnectionId, Id = l.JiraIssueId, ExternalId = l.IssueExternalId }
                        equals new { i.ConnectionId, i.Id, i.ExternalId }
                        orderby l.Id
                        select new { Link = l, Issue = i }, offset, take, ct);
                    var executionIds = defectPage.items.Select(x => x.Link.TestExecutionId)
                        .OfType<Guid>().Distinct().ToArray();
                    var failed = await (from e in executions join t in cases on e.TestCaseId equals t.Id
                        where executionIds.Contains(e.Id) && e.Outcome == "failed"
                        select new { e.Id, e.TestCaseId, e.Sequence, t.EvidenceId })
                        .ToDictionaryAsync(x => x.Id, ct);
                    var caseIds = failed.Values.Select(x => x.TestCaseId).Distinct().ToArray();
                    var latest = await executions.Where(e => caseIds.Contains(e.TestCaseId) &&
                            !executions.Any(x => x.TestCaseId == e.TestCaseId && x.Sequence > e.Sequence))
                        .Select(e => new { e.Id, e.TestCaseId, e.Sequence, e.Outcome })
                        .ToDictionaryAsync(e => e.TestCaseId, ct);
                    var defectItems = defectPage.items.Select(x =>
                    {
                        var l = x.Link;
                        var i = x.Issue;
                        var f = l.TestExecutionId is Guid id ? failed.GetValueOrDefault(id) : null;
                        if (f?.EvidenceId != l.EvidenceId) f = null;
                        var last = f is null ? null : latest.GetValueOrDefault(f.TestCaseId);
                        var retest = l.EvidenceId != evidence ? "needsReview" :
                            l.TestExecutionId is null ? "notLinked" : f is null ? "unavailable" :
                            last is null || last.Sequence <= f.Sequence ? "pending" :
                            last.Outcome switch { "passed" => "reportedPassed", "failed" => "reportedFailed",
                                "blocked" => "blocked", _ => "unknown" };
                        return new { linkId = l.Id, l.RequirementId, l.SourceId, l.EvidenceId, l.SourceVersion,
                            l.ConnectionId, jiraCloudId = i.CloudId, l.JiraIssueId, l.IssueExternalId,
                            issueKey = i.Key, i.Status, i.StatusCategory, l.CreatedAtUtc,
                            defectState = i.StatusCategory == "done" ? "closedInJira" :
                                i.StatusCategory is "new" or "indeterminate" ? "open" : "unknown",
                            linkState = l.EvidenceId == evidence ? "confirmed" : "needsReview",
                            testExecutionId = f?.Id, testCaseId = f?.TestCaseId,
                            latestTestExecutionId = last?.Id, latestTestOutcome = last?.Outcome,
                            retestState = retest,
                            syncState = i.SyncStatus == JiraSyncStatus.Completed ? "available" : "partial" };
                    }).ToArray();
                    return Envelope(defectItems, defectPage.nextOffset);
                default:
                    return BadRequest(new { code = "unsupported_traceability_record_kind" });
            }
        }, ct, expectedLifecycleRevision);

    private IQueryable<TraceabilityChange> ChangesFor(string companyId) =>
        db.Set<TraceabilityChange>().AsNoTracking().Where(x => x.CompanyId == companyId);

    private sealed class RequirementRow
    {
        public Guid RequirementId { get; init; }
        public Guid EvidenceId { get; init; }
        public required string ProjectId { get; init; }
        public Guid SourceId { get; init; }
        public int SourceVersion { get; init; }
        public KnowledgeSourceKind SourceKind { get; init; }
        public required string SourceTitle { get; init; }
        public required string Requirement { get; init; }
        public required string Quote { get; init; }
        public int QuoteOffset { get; init; }
        public DateTime? ApprovedAtUtc { get; init; }
    }

    private IQueryable<RequirementRow> Current(string companyId) => RequirementRows(companyId, true);
    private IQueryable<RequirementRow> Versions(string companyId) => RequirementRows(companyId, false);

    private IQueryable<RequirementRow> RequirementRows(string companyId, bool currentOnly) =>
        from s in db.Set<KnowledgeSource>().AsNoTracking()
        join p in db.Projects.IgnoreQueryFilters().AsNoTracking() on s.ProjectId equals p.ProjectId
        join v in db.Set<KnowledgeSourceVersion>().AsNoTracking() on s.Id equals v.SourceId
        join e in db.Set<KnowledgeEvidence>().AsNoTracking()
            on new { v.SourceId, v.Number } equals new { e.SourceId, Number = e.Version }
        where s.CompanyId == companyId && p.CompanyId == companyId && p.ClientId == s.ClientId &&
            db.Clients.IgnoreQueryFilters().Any(c => c.CompanyId == companyId && c.ClientId == s.ClientId) &&
            !s.Withdrawn && s.PublishedVersion != null &&
            (currentOnly ? v.Number == s.PublishedVersion : v.Number <= s.PublishedVersion) &&
            (s.Kind == KnowledgeSourceKind.Requirements || s.Kind == KnowledgeSourceKind.MeetingNotes) &&
            v.Status == KnowledgeSourceStatus.Published && e.Kind == KnowledgeEvidenceKind.Requirement &&
            e.Decision == KnowledgeEvidenceDecision.Approved
        select new RequirementRow
        {
            RequirementId = e.RequirementIdentityId ?? e.Id, EvidenceId = e.Id,
            ProjectId = p.ProjectId, SourceId = s.Id, SourceVersion = v.Number, SourceKind = s.Kind,
            SourceTitle = v.Title, Requirement = e.Text, Quote = e.Quote, QuoteOffset = e.QuoteOffset,
            ApprovedAtUtc = v.ReviewedAtUtc
        };

    private static bool ValidScope(string? projectId, Guid? sourceId, Guid? requirementId) =>
        (projectId is null || ValidId(projectId)) &&
        (!sourceId.HasValue || (sourceId.Value != Guid.Empty && projectId is not null)) &&
        (!requirementId.HasValue || (requirementId.Value != Guid.Empty && sourceId.HasValue));

    private static bool ValidId(string value) =>
        !string.IsNullOrWhiteSpace(value) && value.Length <= 450 && value == value.Trim() &&
        !value.Any(char.IsControl);

    private static async Task<(List<T> items, int? nextOffset)> PageAsync<T>(
        IQueryable<T> query, int offset, int take, CancellationToken ct)
    {
        var items = await query.Skip(offset).Take(take + 1).ToListAsync(ct);
        var more = items.Count > take;
        if (more) items.RemoveAt(take);
        return (items, more ? offset + items.Count : null);
    }

    private async Task<IActionResult> ReadAsync(string companyId, long? expectedCursor,
        Func<long, string, Task<IActionResult>> read, CancellationToken ct,
        string? expectedLifecycleRevision = null)
    {
        var expected = options.Value.ApiKey;
        if (!Request.Headers.TryGetValue("X-Internal-Api-Key", out var provided) || provided.Count != 1 ||
            string.IsNullOrWhiteSpace(expected) || !CryptographicOperations.FixedTimeEquals(
                SHA256.HashData(Encoding.UTF8.GetBytes(expected)),
                SHA256.HashData(Encoding.UTF8.GetBytes(provided.ToString()))))
            return Unauthorized();
        if (!ValidId(companyId) || expectedCursor is < 0) return BadRequest();
        try
        {
            await using var tx = await db.Database.BeginTransactionAsync(IsolationLevel.Serializable, ct);
            var company = await db.Companies.IgnoreQueryFilters().AsNoTracking()
                .Where(c => c.CompanyId == companyId)
                .Select(c => new { c.CompanyId, c.SuspendedAtUtc, c.LifecycleRevision }).SingleOrDefaultAsync(ct);
            if (company is null || company.CompanyId != companyId) return NotFound();
            if (company.SuspendedAtUtc != null)
                return StatusCode(403, new { code = "organization_suspended" });
            var cursor = await ChangesFor(companyId).MaxAsync(x => (long?)x.Id, ct) ?? 0;
            var revision = company.LifecycleRevision?.ToString("N") ?? "initial";
            if (expectedLifecycleRevision is not null &&
                !string.Equals(expectedLifecycleRevision, revision, StringComparison.Ordinal))
                return Conflict(new { code = "traceability_lifecycle_changed", snapshotCursor = cursor,
                    lifecycleRevision = revision });
            if (expectedCursor.HasValue && expectedCursor.Value != cursor)
                return Conflict(new { code = "traceability_snapshot_changed", snapshotCursor = cursor,
                    lifecycleRevision = revision });
            var result = await read(cursor, revision);
            await tx.CommitAsync(ct);
            return result;
        }
        catch (SqlException ex) when (ex.Number is 1205 or 1222)
        {
            return Conflict(new { code = "traceability_snapshot_busy" });
        }
    }
}
