using System.Data;
using System.Text.Json;
using Microsoft.EntityFrameworkCore;
using SynTrace.Application.Contracts.Authorization;
using SynTrace.Application.DTOs.Requests;
using SynTrace.Application.Exceptions;
using SynTrace.Domain.Entities.Jira;
using SynTrace.Infrastructure.Persistence.Context;
using SynTrace.Infrastructure.Services.Authorization;

namespace SynTrace.Infrastructure.Integrations.Jira;

public sealed class JiraPreviewStore(SynTraceDbContext db, JiraPreviewGateway gateway,
    JiraWriteAuthorizationService authorization, EmployeePermissionReader permissions,
    JiraPreviewMetadataService metadata, JiraPreviewReviewToken reviewTokens)
{
    private static readonly JsonSerializerOptions Json = new(JsonSerializerDefaults.Web);
    private const int MaxRevision = 20;
    private static readonly TimeSpan Lifetime = TimeSpan.FromMinutes(30);

    internal static bool SameScope(JiraWriteAuthority a, JiraWriteAuthority b) =>
        (a with { Targets = b.Targets }) == b && a.Targets.SequenceEqual(b.Targets);

    private static JiraWriteTargetRequest[] Selections(JiraWriteAuthority scope) =>
        scope.Targets.Select(t => new JiraWriteTargetRequest(t.Operation, t.IssueKey)).ToArray();

    private static JiraWriteAuthority Scope(JiraWritePreviewRevision row) =>
        JsonSerializer.Deserialize<JiraWriteAuthority>(row.ScopeJson, Json)
            ?? throw new RequestFailureException(409, "Stored preview is unavailable.");

    private static JsonElement[] Plan(JiraWritePreviewRevision row) =>
        JsonSerializer.Deserialize<JsonElement[]>(row.ActionsJson, Json)
            ?? throw new RequestFailureException(409, "Stored preview is unavailable.");

    private async Task<JiraWritePreviewRevision> LatestAsync(string company, string employee, Guid id, CancellationToken ct)
    {
        var row = await db.Set<JiraWritePreviewRevision>().AsNoTracking()
            .Where(x => x.PreviewId == id && x.CompanyId == company && x.EmployeeId == employee)
            .OrderByDescending(x => x.Revision).FirstOrDefaultAsync(ct);
        if (row is null || row.CompanyId != company || row.EmployeeId != employee)
            throw new RequestFailureException(404, "Jira preview not found.");
        return row;
    }

    private static void RequireDraft(JiraWritePreviewRevision row, int? expected = null)
    {
        if (row.Status != "draft" || row.ExpiresAtUtc <= DateTime.UtcNow ||
            (expected.HasValue && row.Revision != expected.Value))
            throw new RequestFailureException(409, "Jira preview expired, discarded or changed. Reload or start again.");
    }

    private async Task RecheckLocalAsync(JiraWriteAuthority scope, CancellationToken ct)
    {
        var current = await authorization.ResolveLocalAsync(scope.CompanyId, scope.EmployeeId,
            scope.ProjectId, Selections(scope), ct);
        if (!SameScope(scope, current))
            throw new RequestFailureException(409, "Jira authorization changed. Start a new preview.");
    }

    private async Task RecheckLiveAsync(JiraWriteAuthority scope, CancellationToken ct)
    {
        var current = await authorization.AuthorizeAsync(scope.CompanyId, scope.EmployeeId,
            new JiraWriteAuthorizationRequest { ProjectId = scope.ProjectId, Actions = Selections(scope) }, ct);
        if (!SameScope(scope, current))
            throw new RequestFailureException(409, "Jira authorization changed. Start a new preview.");
    }

    public async Task<object> CreateAsync(string company, string employee, JiraPreviewRequest input, CancellationToken ct)
    {
        var generated = await gateway.PreviewAsync(company, employee, input, ct);
        if (generated.Status == "clarification") return Clarification(generated, null);
        await using var tx = await db.Database.BeginTransactionAsync(IsolationLevel.Serializable, ct);
        await RecheckLocalAsync(generated.Authority, ct);
        var now = DateTime.UtcNow;
        var row = NewRow(Guid.NewGuid(), 1, generated, now, now.Add(Lifetime));
        await AppendAsync(row, "JiraPreview.Create", [], ["revision:1"], ct);
        await tx.CommitAsync(ct);
        return Response(row, generated.Authority, generated.Actions);
    }

    public async Task<object> ReadAsync(string company, string employee, Guid id, CancellationToken ct)
    {
        var row = await LatestAsync(company, employee, id, ct);
        if (row.Status != "confirmed") RequireDraft(row);
        var scope = Scope(row);
        await RecheckLiveAsync(scope, ct);
        await using var tx = await db.Database.BeginTransactionAsync(IsolationLevel.Serializable, ct);
        var latest = await LatestAsync(company, employee, id, ct);
        if (latest.Revision != row.Revision || latest.Status != row.Status)
            throw new RequestFailureException(409, "Jira preview changed. Reload.");
        if (latest.Status != "confirmed") RequireDraft(latest, row.Revision);
        await RecheckLocalAsync(scope, ct);
        var response = latest.Status == "confirmed" ? ConfirmationResponse(latest, scope) :
            Response(latest, scope, Plan(latest));
        await tx.CommitAsync(ct);
        return response;
    }

    public async Task<object> ReviseAsync(string company, string employee, Guid id,
        JiraPreviewRevisionRequest input, CancellationToken ct)
    {
        var row = await LatestAsync(company, employee, id, ct);
        RequireDraft(row, input.ExpectedRevision);
        if (row.Revision >= MaxRevision) throw new RequestFailureException(409, "Preview revision limit reached.");
        var prior = Scope(row);
        var generated = await gateway.PreviewAsync(company, employee, new JiraPreviewRequest
        {
            ProjectId = row.ProjectId, Instruction = input.Instruction, Actions = Selections(prior)
        }, ct, prior, Plan(row));
        await using var tx = await db.Database.BeginTransactionAsync(IsolationLevel.Serializable, ct);
        var latest = await LatestAsync(company, employee, id, ct);
        RequireDraft(latest, input.ExpectedRevision);
        await RecheckLocalAsync(generated.Authority, ct);
        if (generated.Status == "clarification")
        {
            await tx.CommitAsync(ct);
            return Clarification(generated, latest);
        }
        var next = NewRow(id, latest.Revision + 1, generated, DateTime.UtcNow, latest.ExpiresAtUtc);
        await AppendAsync(next, "JiraPreview.Revise", ["revision:" + latest.Revision],
            ["revision:" + next.Revision], ct);
        await tx.CommitAsync(ct);
        return Response(next, generated.Authority, generated.Actions);
    }

    public async Task<object> ResolveMetadataAsync(string company, string employee, Guid id,
        JiraPreviewMetadataRequest input, CancellationToken ct)
    {
        var row = await LatestAsync(company, employee, id, ct);
        RequireDraft(row, input.ExpectedRevision);
        var scope = Scope(row);
        await RecheckLiveAsync(scope, ct);
        var actions = Plan(row);
        var resolved = await metadata.ResolveAsync(scope, actions, input.Choices, ct);
        await RecheckLiveAsync(scope, ct);
        await using var tx = await db.Database.BeginTransactionAsync(IsolationLevel.Serializable, ct);
        var latest = await LatestAsync(company, employee, id, ct);
        RequireDraft(latest, input.ExpectedRevision);
        await RecheckLocalAsync(scope, ct);
        var ready = resolved.All(a => a.Blockers.Count == 0);
        var elevated = RequiresElevatedConfirmation(actions);
        // Bulk/destructive confirmation is deliberately not available before JW-08.
        var review = ready && !elevated ? JiraPreviewReviewToken.Build(latest, scope, resolved) : null;
        var challenge = review is null ? ((string Token, DateTime ExpiresAtUtc)?)null :
            reviewTokens.Issue(review, DateTime.SpecifyKind(latest.ExpiresAtUtc, DateTimeKind.Utc));
        await tx.CommitAsync(ct);
        return new
        {
            contractVersion = 1, previewId = id, revision = row.Revision, row.ProjectId, scope.ProjectKey,
            state = ready ? "readyForConfirmation" : "needsInput",
            actions = resolved, checkedAtUtc = DateTime.UtcNow,
            confirmationAvailable = challenge.HasValue,
            requiresExplicitBulkOrDestructiveConfirmation = elevated,
            reviewToken = challenge?.Token, reviewExpiresAtUtc = challenge?.ExpiresAtUtc,
            // This is an observation only; selections are not saved or executable yet.
            persisted = false, executionEnabled = false
        };
    }

    private static bool RequiresElevatedConfirmation(JsonElement[] actions) =>
        JiraWriteOperationPolicy.RequiresExplicitBulkOrDestructiveConfirmation(
            actions.Select(a => a.GetProperty("operation").GetString()!).ToArray());

    public async Task<object> ConfirmAsync(string company, string employee, Guid id,
        JiraPreviewConfirmationRequest input, CancellationToken ct)
    {
        if (!input.Confirmed || input.ExpectedRevision is < 1 or > MaxRevision)
            throw new RequestFailureException(400, "Explicit confirmation of the reviewed Jira preview is required.");
        var fingerprint = reviewTokens.Read(input.ReviewToken);
        var row = await LatestAsync(company, employee, id, ct);
        RequireDraft(row, input.ExpectedRevision);
        var scope = Scope(row);
        var actions = Plan(row);
        if (RequiresElevatedConfirmation(actions))
            throw new RequestFailureException(409, "Bulk and destructive confirmation is not enabled.");

        await RecheckLiveAsync(scope, ct);
        var resolved = await metadata.ResolveAsync(scope, actions, input.Choices, ct);
        if (resolved.Any(a => a.Blockers.Count != 0))
            throw new RequestFailureException(409, "Jira metadata requires new input. Review the preview again.");
        var review = JiraPreviewReviewToken.Build(row, scope, resolved);
        if (!JiraPreviewReviewToken.Matches(fingerprint, review))
            throw new RequestFailureException(409, "The reviewed actions or Jira metadata changed. Review again.");
        await RecheckLiveAsync(scope, ct);

        // Do not hold locks during Jira HTTP calls. Commit only if the exact
        // draft and local authority are still current, and the token still valid.
        await using var tx = await db.Database.BeginTransactionAsync(IsolationLevel.Serializable, ct);
        var latest = await LatestAsync(company, employee, id, ct);
        RequireDraft(latest, input.ExpectedRevision);
        await RecheckLocalAsync(scope, ct);
        if (!JiraPreviewReviewToken.Matches(reviewTokens.Read(input.ReviewToken),
                JiraPreviewReviewToken.Build(latest, scope, resolved)))
            throw new RequestFailureException(409, "The reviewed preview changed. Review again.");
        var confirmed = new JiraWritePreviewRevision
        {
            PreviewId = id, Revision = latest.Revision + 1, CompanyId = company, EmployeeId = employee,
            ProjectId = latest.ProjectId, Status = "confirmed", ScopeJson = latest.ScopeJson,
            ActionsJson = latest.ActionsJson, CreatedAtUtc = DateTime.UtcNow, ExpiresAtUtc = latest.ExpiresAtUtc,
            ConfirmationJson = JsonSerializer.Serialize(new
            {
                contractVersion = 1, reviewedRevision = latest.Revision,
                reviewFingerprint = review.Fingerprint, resolvedActions = review.Actions
            }, Json)
        };
        await AppendAsync(confirmed, "JiraPreview.Confirm", ["draft", "revision:" + latest.Revision],
            ["confirmed", "revision:" + confirmed.Revision], ct);
        await tx.CommitAsync(ct);
        return ConfirmationResponse(confirmed, scope);
    }

    private static object ConfirmationResponse(JiraWritePreviewRevision row, JiraWriteAuthority scope) =>
        new
        {
            contractVersion = 1, status = "confirmed", row.PreviewId, row.Revision,
            reviewedRevision = row.Revision - 1, row.ProjectId, scope.ProjectKey,
            confirmedAtUtc = row.CreatedAtUtc, row.ExpiresAtUtc,
            persisted = true, executionEnabled = false, executed = false,
            executionState = "notStarted"
        };

    // Owners can discard even after write grants or Jira consent are removed.
    // No stored content is returned on this path.
    public async Task DiscardAsync(string company, string employee, Guid id, int expected, CancellationToken ct)
    {
        await using var tx = await db.Database.BeginTransactionAsync(IsolationLevel.Serializable, ct);
        if (await permissions.LoadAsync(company, employee, ct) is null)
            throw new RequestFailureException(403, "Organization access is restricted.");
        var row = await LatestAsync(company, employee, id, ct);
        RequireDraft(row, expected);
        var discarded = new JiraWritePreviewRevision
        {
            PreviewId = id, Revision = row.Revision + 1, CompanyId = company, EmployeeId = employee,
            ProjectId = row.ProjectId, Status = "discarded", ScopeJson = "{}", ActionsJson = "[]",
            CreatedAtUtc = DateTime.UtcNow, ExpiresAtUtc = row.ExpiresAtUtc
        };
        await AppendAsync(discarded, "JiraPreview.Discard", ["draft"], ["discarded"], ct);
        await tx.CommitAsync(ct);
    }

    private static JiraWritePreviewRevision NewRow(Guid id, int revision, JiraPreviewGateway.GeneratedPreview generated,
        DateTime now, DateTime expires) => new()
    {
        PreviewId = id, Revision = revision, CompanyId = generated.Authority.CompanyId,
        EmployeeId = generated.Authority.EmployeeId, ProjectId = generated.Authority.ProjectId,
        Status = "draft", ScopeJson = JsonSerializer.Serialize(generated.Authority, Json),
        ActionsJson = JsonSerializer.Serialize(generated.Actions, Json), CreatedAtUtc = now, ExpiresAtUtc = expires
    };

    private async Task AppendAsync(JiraWritePreviewRevision row, string operation,
        string[] before, string[] after, CancellationToken ct)
    {
        db.Set<JiraWritePreviewRevision>().Add(row);
        AuthorizationAudit.StageDelta(db, row.CompanyId, row.EmployeeId, operation, "JiraWritePreview",
            row.PreviewId.ToString("D"), before, after);
        try { await db.SaveChangesAsync(ct); }
        catch (DbUpdateException ex) when (ex.GetBaseException() is Microsoft.Data.SqlClient.SqlException
            { Number: 2601 or 2627 or 1205 })
        { throw new RequestFailureException(409, "Jira preview changed. Reload before retrying."); }
    }

    private static object Clarification(JiraPreviewGateway.GeneratedPreview generated, JiraWritePreviewRevision? row) =>
        new
        {
            contractVersion = 1, status = "clarification", generated.Authority.ProjectId, generated.Authority.ProjectKey,
            question = generated.Question, actions = Array.Empty<object>(), totalActionsIncludingSubtasks = 0,
            previewId = row?.PreviewId, revision = row?.Revision, expiresAtUtc = row?.ExpiresAtUtc,
            requiresExplicitBulkOrDestructiveConfirmation = false, confirmationRequired = false,
            persisted = row is not null, executionEnabled = false
        };

    private static object Response(JiraWritePreviewRevision row, JiraWriteAuthority scope, JsonElement[] actions) =>
        new
        {
            contractVersion = 1, status = "preview", row.ProjectId, scope.ProjectKey, question = (string?)null,
            actions, row.PreviewId, row.Revision, row.CreatedAtUtc, row.ExpiresAtUtc,
            totalActionsIncludingSubtasks = actions.Sum(a => 1 +
                (a.TryGetProperty("subtasks", out var children) ? children.GetArrayLength() : 0)),
            requiresExplicitBulkOrDestructiveConfirmation = JiraWriteOperationPolicy.RequiresExplicitBulkOrDestructiveConfirmation(
                actions.Select(a => a.GetProperty("operation").GetString()!).ToArray()),
            confirmationRequired = true, persisted = true, executionEnabled = false
        };
}
