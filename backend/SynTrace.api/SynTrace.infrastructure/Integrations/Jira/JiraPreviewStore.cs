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
    JiraPreviewMetadataService metadata, JiraPreviewReviewToken reviewTokens, JiraApiClient jira)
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

    private async Task RecheckHistoricalLocalAsync(JiraWriteAuthority scope, CancellationToken ct)
    {
        var current = await authorization.ResolveLocalAsync(scope.CompanyId, scope.EmployeeId,
            scope.ProjectId, Selections(scope), ct, resolveTargets: false);
        if ((scope with { Targets = current.Targets }) != current)
            throw new RequestFailureException(409, "Jira authorization changed. Historical results are restricted.");
    }

    private static JiraWriteAuthority StepScope(JiraMutationPlan plan, JiraMutationStep step)
    {
        var operation = step.Operation == "createSubtask" ? "create" : step.Operation;
        var target = plan.Authority.Targets.FirstOrDefault(t => t.Operation == operation &&
            t.IssueKey == step.TargetIssueKey)
            ?? throw new RequestFailureException(409, "Stored Jira step target changed.");
        return plan.Authority with { Targets = new[] { target } };
    }

    private async Task RecheckStepLocalAsync(JiraMutationPlan plan, int index, CancellationToken ct)
    {
        // Still require ALL original plan grants, including bulk permission,
        // and the same project/actor/revision. Only target existence is narrowed.
        await RecheckHistoricalLocalAsync(plan.Authority, ct);
        await RecheckLocalAsync(StepScope(plan, plan.Steps[index]), ct);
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
        var explicitText = ExplicitConfirmationText(actions);
        var review = ready ? JiraPreviewReviewToken.Build(latest, scope, resolved) : null;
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
            explicitConfirmationText = challenge.HasValue ? explicitText : null,
            reviewedActions = actions,
            totalActionsIncludingSubtasks = TotalActions(actions),
            deleteSubtasks = false,
            creationCorrelationMarkerAdded = actions.Any(a => a.GetProperty("operation").GetString() == "create"),
            reviewToken = challenge?.Token, reviewExpiresAtUtc = challenge?.ExpiresAtUtc,
            // This is an observation only; selections are not saved or executable yet.
            persisted = false, executionEnabled = false
        };
    }

    private static bool RequiresElevatedConfirmation(JsonElement[] actions) =>
        JiraWriteOperationPolicy.RequiresExplicitBulkOrDestructiveConfirmation(
            actions.Select(a => a.GetProperty("operation").GetString()!).ToArray());

    private static int TotalActions(JsonElement[] actions) =>
        actions.Sum(a => 1 + (a.TryGetProperty("subtasks", out var children) ? children.GetArrayLength() : 0));

    private static string? ExplicitConfirmationText(JsonElement[] actions)
    {
        if (!RequiresElevatedConfirmation(actions)) return null;
        var hasDelete = actions.Any(a => a.GetProperty("operation").GetString() == "delete");
        if (actions.Length == 1) return "DELETE " + actions[0].GetProperty("issueKey").GetString();
        var count = TotalActions(actions).ToString(System.Globalization.CultureInfo.InvariantCulture);
        return "CONFIRM BULK " + count + " ACTIONS" + (hasDelete ? " INCLUDING DELETE" : "");
    }

    private static void RequireExplicitConfirmation(JsonElement[] actions, string? supplied)
    {
        var expected = ExplicitConfirmationText(actions);
        if (!string.Equals(expected, supplied, StringComparison.Ordinal))
            throw new RequestFailureException(400, "Explicit confirmation text must match the reviewed Jira plan.");
    }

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
        RequireExplicitConfirmation(actions, input.ExplicitConfirmationText);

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
        RequireExplicitConfirmation(Plan(latest), input.ExplicitConfirmationText);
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
                contractVersion = RequiresElevatedConfirmation(actions) ? 3 : 2, reviewedRevision = latest.Revision,
                reviewFingerprint = review.Fingerprint, resolvedActions = review.Actions,
                explicitConfirmationText = input.ExplicitConfirmationText
            }, Json)
        };
        await AppendAsync(confirmed, RequiresElevatedConfirmation(actions)
                ? "JiraPreview.ConfirmElevated" : "JiraPreview.Confirm",
            ["draft", "revision:" + latest.Revision], ["confirmed", "revision:" + confirmed.Revision], ct);
        await tx.CommitAsync(ct);
        return ConfirmationResponse(confirmed, scope);
    }

    private sealed record StoredConfirmation(int ContractVersion, int ReviewedRevision, string ReviewFingerprint,
        JiraPreviewReviewToken.ResolvedAction[] ResolvedActions, string? ExplicitConfirmationText = null);

    // Read-only execution preflight. It reports whether this confirmed project
    // is eligible for Staging dispatch; it never claims or sends a step.
    public async Task<object> PrepareExecutionAsync(string company, string employee, Guid id,
        JiraExecutionPrepareRequest input, CancellationToken ct)
    {
        var plan = await BuildExecutionPlanAsync(company, employee, id, input.ExpectedRevision, ct);
        return new
        {
            contractVersion = 1, previewId = id, revision = plan.ConfirmedRevision,
            projectId = plan.Authority.ProjectId, projectKey = plan.Authority.ProjectKey,
            state = "prepared", planFingerprint = plan.PlanFingerprint,
            steps = plan.Steps.Select(s => new
            {
                s.StepIndex, s.ActionIndex, s.Operation, issueKey = s.TargetIssueKey,
                s.ParentStepIndex
            }),
            executionEnabled = jira.DurableMutationDispatchReady(plan.Authority.CloudId, plan.Authority.ProjectKey),
            executed = false, executionState = "notStarted"
        };
    }

    internal async Task<JiraMutationPlan> BuildExecutionPlanAsync(string company, string employee,
        Guid id, int expectedRevision, CancellationToken ct)
    {
        var row = await LatestAsync(company, employee, id, ct);
        if (row.Status != "confirmed" || row.Revision != expectedRevision || row.ExpiresAtUtc <= DateTime.UtcNow ||
            row.ConfirmationJson is null)
            throw new RequestFailureException(409, "A current confirmed Jira preview is required.");
        var confirmation = JsonSerializer.Deserialize<StoredConfirmation>(row.ConfirmationJson, Json);
        if (confirmation is null || confirmation.ContractVersion is not (2 or 3) ||
            confirmation.ReviewedRevision != row.Revision - 1 || confirmation.ResolvedActions is null)
            throw new RequestFailureException(409, "This preview must be reviewed and confirmed again.");
        var scope = Scope(row);
        var actions = Plan(row);
        var elevated = RequiresElevatedConfirmation(actions);
        if (confirmation.ContractVersion != (elevated ? 3 : 2) ||
            !string.Equals(confirmation.ExplicitConfirmationText, ExplicitConfirmationText(actions), StringComparison.Ordinal))
            throw new RequestFailureException(409, "The required explicit Jira confirmation is missing. Review again.");
        var draft = await db.Set<JiraWritePreviewRevision>().AsNoTracking().SingleOrDefaultAsync(x =>
            x.PreviewId == id && x.Revision == confirmation.ReviewedRevision &&
            x.CompanyId == company && x.EmployeeId == employee, ct);
        if (draft is null || draft.Status != "draft" || draft.ActionsJson != row.ActionsJson ||
            draft.ScopeJson != row.ScopeJson || draft.ExpiresAtUtc != row.ExpiresAtUtc)
            throw new RequestFailureException(409, "The confirmed draft does not match its reviewed revision.");
        var choices = confirmation.ResolvedActions.Select(a => new JiraPreviewActionChoice
        {
            ActionIndex = a.ActionIndex, IssueTypeId = a.IssueType?.Id, SubtaskTypeId = a.SubtaskType?.Id,
            AssigneeAccountId = a.Assignee?.Id, TransitionId = a.Transition?.Id
        }).ToArray();

        await RecheckLiveAsync(scope, ct);
        var resolved = await metadata.ResolveAsync(scope, actions, choices, ct);
        if (resolved.Any(a => a.Blockers.Count != 0))
            throw new RequestFailureException(409, "Jira metadata changed. Start a new preview.");
        var review = JiraPreviewReviewToken.Build(draft, scope, resolved);
        if (!JiraPreviewReviewToken.Matches(confirmation.ReviewFingerprint, review))
            throw new RequestFailureException(409, "Reviewed Jira targets or metadata changed. Start a new preview.");
        var plan = JiraMutationPlanCompiler.Compile(id, row.Revision, scope, review.Fingerprint, actions, review.Actions);
        await RecheckLiveAsync(scope, ct);
        await using var tx = await db.Database.BeginTransactionAsync(IsolationLevel.Serializable, ct);
        var latest = await LatestAsync(company, employee, id, ct);
        if (latest.Status != "confirmed" || latest.Revision != row.Revision ||
            latest.ExpiresAtUtc <= DateTime.UtcNow || latest.ConfirmationJson != row.ConfirmationJson ||
            latest.ScopeJson != row.ScopeJson || latest.ActionsJson != row.ActionsJson)
            throw new RequestFailureException(409, "The confirmed preview changed.");
        await RecheckLocalAsync(scope, ct);
        await tx.CommitAsync(ct);
        return plan;
    }

    // The immutable confirmed plan retains its original fingerprint even when
    // a prior successful step changes Jira metadata or deletes an issue.
    // Each not-yet-sent step still needs its own exact, fresh review match.
    private async Task<JiraMutationPlan> BuildExecutionStepPlanAsync(string company, string employee,
        Guid id, int revision, int stepIndex, CancellationToken ct)
    {
        var row = await LatestAsync(company, employee, id, ct);
        if (row.Status != "confirmed" || row.Revision != revision || row.ExpiresAtUtc <= DateTime.UtcNow ||
            row.ConfirmationJson is null)
            throw new RequestFailureException(409, "A current confirmed Jira preview is required.");
        var confirmation = JsonSerializer.Deserialize<StoredConfirmation>(row.ConfirmationJson, Json);
        var actions = Plan(row);
        var scope = Scope(row);
        if (confirmation is null || confirmation.ResolvedActions is null ||
            confirmation.ReviewedRevision != revision - 1 ||
            confirmation.ContractVersion != (RequiresElevatedConfirmation(actions) ? 3 : 2) ||
            !string.Equals(confirmation.ExplicitConfirmationText, ExplicitConfirmationText(actions), StringComparison.Ordinal))
            throw new RequestFailureException(409, "Stored Jira confirmation is unavailable.");
        var draft = await db.Set<JiraWritePreviewRevision>().AsNoTracking().SingleOrDefaultAsync(x =>
            x.PreviewId == id && x.Revision == confirmation.ReviewedRevision &&
            x.CompanyId == company && x.EmployeeId == employee, ct);
        if (draft is null || draft.Status != "draft" || draft.ActionsJson != row.ActionsJson ||
            draft.ScopeJson != row.ScopeJson || draft.ExpiresAtUtc != row.ExpiresAtUtc)
            throw new RequestFailureException(409, "Stored Jira review changed.");

        var plan = JiraMutationPlanCompiler.Compile(id, revision, scope, confirmation.ReviewFingerprint,
            actions, confirmation.ResolvedActions);
        if (stepIndex < 0 || stepIndex >= plan.Steps.Count)
            throw new RequestFailureException(400, "Invalid Jira execution step.");
        var step = plan.Steps[stepIndex];
        var targetScope = StepScope(plan, step);
        var expected = confirmation.ResolvedActions[step.ActionIndex];
        // Recheck the full local grant set before any provider reads.
        await using (var tx = await db.Database.BeginTransactionAsync(IsolationLevel.Serializable, ct))
        {
            await RecheckStepLocalAsync(plan, stepIndex, ct);
            await tx.CommitAsync(ct);
        }
        await RecheckLiveAsync(targetScope, ct);
        var resolved = await metadata.ResolveAsync(targetScope, [actions[step.ActionIndex]],
            [new JiraPreviewActionChoice
            {
                ActionIndex = 0, IssueTypeId = expected.IssueType?.Id, SubtaskTypeId = expected.SubtaskType?.Id,
                AssigneeAccountId = expected.Assignee?.Id, TransitionId = expected.Transition?.Id
            }], ct);
        if (resolved.Count != 1 || resolved[0].Blockers.Count != 0)
            throw new RequestFailureException(409, "Remaining Jira action needs a new review.");
        var current = JiraPreviewReviewToken.Build(draft, targetScope, resolved).Actions.Single()
            with { ActionIndex = expected.ActionIndex };
        if (JsonSerializer.Serialize(current, Json) != JsonSerializer.Serialize(expected, Json))
            throw new RequestFailureException(409, "Remaining Jira action changed. Review it separately.");
        await RecheckLiveAsync(targetScope, ct);
        return plan;
    }

    // Staging is a separate explicit request; /prepare remains read-only.
    // No Jira request is sent here. A later per-step request must pass the
    // Staging/Cloud ID/project allowlist and all live authorization checks.
    public async Task<object> StageExecutionAsync(string company, string employee, Guid id,
        JiraExecutionPrepareRequest input, CancellationToken ct)
    {
        var plan = await BuildExecutionPlanAsync(company, employee, id, input.ExpectedRevision, ct);
        await using var tx = await db.Database.BeginTransactionAsync(IsolationLevel.Serializable, ct);
        var latest = await LatestAsync(company, employee, id, ct);
        if (latest.Status != "confirmed" || latest.Revision != plan.ConfirmedRevision ||
            latest.ExpiresAtUtc <= DateTime.UtcNow || !SameScope(Scope(latest), plan.Authority))
            throw new RequestFailureException(409, "The confirmed Jira plan changed.");
        await RecheckLocalAsync(plan.Authority, ct);
        var existing = await ExecutionRowsAsync(latest, ct);
        var expected = plan.Steps.Select(s => new JiraExecutionStep
        {
            PreviewId = id, Revision = plan.ConfirmedRevision, StepIndex = s.StepIndex,
            ActionIndex = s.ActionIndex, ParentStepIndex = s.ParentStepIndex, Operation = s.Operation,
            PlanFingerprint = plan.PlanFingerprint,
            StepFingerprint = StepFingerprint(s),
            TargetIssueId = s.TargetIssueId, TargetIssueKey = s.TargetIssueKey,
            CreatedAtUtc = DateTime.UtcNow, State = "pending"
        }).ToArray();

        if (existing.Length != 0)
        {
            if (existing.Length != expected.Length || existing.Where((s, i) =>
                s.StepIndex != expected[i].StepIndex || s.PlanFingerprint != expected[i].PlanFingerprint ||
                s.StepFingerprint != expected[i].StepFingerprint).Any())
                throw new RequestFailureException(409, "The staged Jira plan does not match the reviewed plan.");
            await tx.CommitAsync(ct);
            return ExecutionResponse(latest, plan.Authority, existing);
        }

        db.Set<JiraExecutionStep>().AddRange(expected);
        AuthorizationAudit.StageDelta(db, company, employee, "JiraPreview.StageExecution", "JiraWritePreview",
            id.ToString("D"), ["confirmed"], ["staged", "revision:" + latest.Revision]);
        try { await db.SaveChangesAsync(ct); }
        catch (DbUpdateException ex) when (ex.GetBaseException() is Microsoft.Data.SqlClient.SqlException
            { Number: 2601 or 2627 or 1205 })
        { throw new RequestFailureException(409, "Jira execution staging changed. Reload before retrying."); }
        await tx.CommitAsync(ct);
        return ExecutionResponse(latest, plan.Authority, expected);
    }

    private static string StepFingerprint(JiraMutationStep step) =>
        Convert.ToHexString(System.Security.Cryptography.SHA256.HashData(
            JsonSerializer.SerializeToUtf8Bytes(step, Json)));

    // Internal only. A successful claim is a durable fence, NOT permission to
    // send a request yet. JW-09C must bind dispatch and outcome recording to
    // this attempt. No public route or worker calls this method in this stage.
    internal sealed record ExecutionClaim(JiraMutationPlan Plan, int StepIndex, Guid AttemptId,
        string? DurableParentIssueId);

    internal async Task<ExecutionClaim> ClaimExecutionStepAsync(string company, string employee,
        Guid id, int revision, int stepIndex, CancellationToken ct)
    {
        var plan = await BuildExecutionStepPlanAsync(company, employee, id, revision, stepIndex, ct);
        if (stepIndex < 0 || stepIndex >= plan.Steps.Count)
            throw new RequestFailureException(400, "Invalid Jira execution step.");
        var step = plan.Steps[stepIndex];
        if (step.StepIndex != stepIndex)
            throw new RequestFailureException(409, "Invalid staged Jira execution order.");

        await using var tx = await db.Database.BeginTransactionAsync(IsolationLevel.Serializable, ct);
        var owner = await LatestAsync(company, employee, id, ct);
        if (owner.Status != "confirmed" || owner.Revision != revision ||
            owner.ExpiresAtUtc <= DateTime.UtcNow || !SameScope(Scope(owner), plan.Authority))
            throw new RequestFailureException(409, "The confirmed Jira plan changed.");
        await RecheckStepLocalAsync(plan, stepIndex, ct);

        var rows = await ExecutionRowsAsync(owner, ct);
        if (rows.Length != plan.Steps.Count || rows.Where((r, i) =>
            r.StepIndex != i || r.PlanFingerprint != plan.PlanFingerprint ||
            r.StepFingerprint != StepFingerprint(plan.Steps[i])).Any())
            throw new RequestFailureException(409, "Stage the exact confirmed Jira plan first.");

        // Strict sequential execution. Unknown or in-flight attempts never
        // become eligible simply because time has passed or a worker restarted.
        var target = rows[stepIndex];
        if (target.State != "pending" || target.AttemptId.HasValue ||
            rows.Take(stepIndex).Any(r => r.State != "succeeded") ||
            rows.Skip(stepIndex + 1).Any(r => r.State != "pending" || r.AttemptId.HasValue))
            throw new RequestFailureException(409, "Jira execution step is not eligible for a new attempt.");

        string? parentIssueId = null;
        if (step.ParentStepIndex is int parentIndex)
        {
            if (parentIndex < 0 || parentIndex >= stepIndex)
                throw new RequestFailureException(409, "Invalid Jira parent dependency.");
            var parent = rows[parentIndex];
            parentIssueId = parent.ResultIssueId;
            if (parent.Operation != "create" || parent.State != "succeeded" ||
                string.IsNullOrWhiteSpace(parentIssueId) || parentIssueId.Length > 64 ||
                !parentIssueId.All(char.IsAsciiDigit) || string.IsNullOrWhiteSpace(parent.ResultIssueKey))
                throw new RequestFailureException(409, "A durable Jira parent result is required.");
        }

        var attemptId = Guid.NewGuid();
        var now = DateTime.UtcNow;
        if (owner.ExpiresAtUtc <= now)
            throw new RequestFailureException(409, "The confirmed Jira plan expired.");
        // Conditional write is the final database fence; never reuse a claim
        // from another request, even if the caller observes the same plan.
        var affected = await db.Set<JiraExecutionStep>()
            .Where(r => r.PreviewId == id && r.Revision == revision &&
                r.StepIndex == stepIndex && r.State == "pending" && r.AttemptId == null &&
                r.PlanFingerprint == plan.PlanFingerprint && r.StepFingerprint == target.StepFingerprint)
            .ExecuteUpdateAsync(set => set
                .SetProperty(r => r.State, "claimed")
                .SetProperty(r => r.AttemptId, (Guid?)attemptId)
                .SetProperty(r => r.AttemptStartedAtUtc, (DateTime?)now), ct);
        if (affected != 1)
            throw new RequestFailureException(409, "The Jira execution step has already been claimed.");

        AuthorizationAudit.StageDelta(db, company, employee, "JiraPreview.ClaimExecutionStep",
            "JiraWritePreview", id.ToString("D"),
            ["pending", "step:" + stepIndex],
            ["claimed", "revision:" + revision, "step:" + stepIndex, "attempt:" + attemptId.ToString("D")]);
        await db.SaveChangesAsync(ct);
        await tx.CommitAsync(ct);
        return new(plan, stepIndex, attemptId, parentIssueId);
    }

    // The permit exists only after the claimed -> sending transaction commits.
    // A repeated invocation with the same permit cannot enter transport twice.
    internal sealed class ExecutionDispatchPermit(ExecutionClaim claim, Func<CancellationToken, Task> revalidate)
    {
        private int consumed;
        internal ExecutionClaim Claim { get; } = claim;
        internal Task RevalidateAsync(CancellationToken ct) => revalidate(ct);
        internal bool TryConsume() => Interlocked.Exchange(ref consumed, 1) == 0;
    }

    internal async Task<JiraApiClient.MutationOutcome> DispatchClaimedStepAsync(
        ExecutionClaim claim, CancellationToken ct)
    {
        var plan = claim.Plan;
        var scope = plan.Authority;
        // Recheck the project-scoped Staging gate before claiming the sending fence.
        if (!jira.DurableMutationDispatchReady(scope.CloudId, scope.ProjectKey))
            return new("blockedPendingLedger");
        var fresh = await BuildExecutionStepPlanAsync(scope.CompanyId, scope.EmployeeId,
            plan.PreviewId, plan.ConfirmedRevision, claim.StepIndex, ct);
        if (fresh.PlanFingerprint != plan.PlanFingerprint ||
            claim.StepIndex < 0 || claim.StepIndex >= fresh.Steps.Count)
            throw new RequestFailureException(409, "The reviewed Jira plan changed.");
        var step = fresh.Steps[claim.StepIndex];
        var fingerprint = StepFingerprint(step);

        await using (var tx = await db.Database.BeginTransactionAsync(IsolationLevel.Serializable, ct))
        {
            var owner = await LatestAsync(scope.CompanyId, scope.EmployeeId, plan.PreviewId, ct);
            if (owner.Status != "confirmed" || owner.Revision != plan.ConfirmedRevision ||
                owner.ExpiresAtUtc <= DateTime.UtcNow || !SameScope(Scope(owner), scope))
                throw new RequestFailureException(409, "The confirmed Jira plan changed.");
            await RecheckStepLocalAsync(fresh, claim.StepIndex, ct);

            var rows = await ExecutionRowsAsync(owner, ct);
            if (rows.Length != fresh.Steps.Count || rows.Where((r, i) =>
                r.StepIndex != i || r.PlanFingerprint != fresh.PlanFingerprint ||
                r.StepFingerprint != StepFingerprint(fresh.Steps[i])).Any() ||
                rows.Take(claim.StepIndex).Any(r => r.State != "succeeded") ||
                rows.Skip(claim.StepIndex + 1).Any(r => r.State != "pending" || r.AttemptId.HasValue))
                throw new RequestFailureException(409, "The staged Jira plan changed.");

            if (step.ParentStepIndex is int parentIndex)
            {
                if (parentIndex < 0 || parentIndex >= claim.StepIndex ||
                    rows[parentIndex].State != "succeeded" ||
                    rows[parentIndex].ResultIssueId != claim.DurableParentIssueId ||
                    string.IsNullOrWhiteSpace(claim.DurableParentIssueId))
                    throw new RequestFailureException(409, "The durable parent result changed.");
            }
            else if (claim.DurableParentIssueId is not null)
                throw new RequestFailureException(409, "Unexpected Jira parent result.");

            if (owner.ExpiresAtUtc <= DateTime.UtcNow)
                throw new RequestFailureException(409, "The confirmed Jira plan expired.");
            var affected = await db.Set<JiraExecutionStep>()
                .Where(r => r.PreviewId == plan.PreviewId && r.Revision == plan.ConfirmedRevision &&
                    r.StepIndex == claim.StepIndex && r.State == "claimed" &&
                    r.AttemptId == claim.AttemptId && r.PlanFingerprint == plan.PlanFingerprint &&
                    r.StepFingerprint == fingerprint)
                .ExecuteUpdateAsync(set => set.SetProperty(r => r.State, "sending")
                    .SetProperty(r => r.AttemptStartedAtUtc, (DateTime?)DateTime.UtcNow), ct);
            if (affected != 1)
                throw new RequestFailureException(409, "The Jira attempt is no longer eligible for dispatch.");
            AuthorizationAudit.StageDelta(db, scope.CompanyId, scope.EmployeeId, "JiraPreview.DispatchExecutionStep",
                "JiraWritePreview", plan.PreviewId.ToString("D"),
                ["claimed", "step:" + claim.StepIndex],
                ["sending", "revision:" + plan.ConfirmedRevision, "step:" + claim.StepIndex,
                    "attempt:" + claim.AttemptId.ToString("D")]);
            await db.SaveChangesAsync(ct);
            await tx.CommitAsync(ct);
        }

        // No SQL locks during HTTP. After the sending fence, any exception is
        // treated conservatively as unknown; never automatically dispatch again.
        JiraApiClient.MutationOutcome outcome;
        try
        {
            outcome = await jira.DispatchPreparedStepOnceAsync(
                new ExecutionDispatchPermit(new(fresh, claim.StepIndex, claim.AttemptId, claim.DurableParentIssueId),
                    token => RecheckSendingFenceAsync(claim, fingerprint, token)), ct);
        }
        catch (Exception)
        {
            outcome = new("unknown");
        }
        outcome = NormalizeOutcome(step, outcome);

        // Recording an already attempted remote effect is independent of HTTP
        // cancellation and current grants. If SQL fails, sending remains
        // durable and must be reconciled, never blindly reset to pending.
        using var saveDeadline = new CancellationTokenSource(TimeSpan.FromSeconds(20));
        await PersistOutcomeAsync(claim, fingerprint, outcome, saveDeadline.Token);
        return outcome;
    }

    // Recheck after transport preflight reads (including the live parent GET).
    // This narrows, but cannot eliminate, the cross-system revocation race.
    private async Task RecheckSendingFenceAsync(ExecutionClaim claim, string fingerprint, CancellationToken ct)
    {
        var plan = claim.Plan;
        var scope = plan.Authority;
        await using var tx = await db.Database.BeginTransactionAsync(IsolationLevel.Serializable, ct);
        var owner = await LatestAsync(scope.CompanyId, scope.EmployeeId, plan.PreviewId, ct);
        if (owner.Status != "confirmed" || owner.Revision != plan.ConfirmedRevision ||
            owner.ExpiresAtUtc <= DateTime.UtcNow || !SameScope(Scope(owner), scope))
            throw new RequestFailureException(409, "The confirmed Jira plan changed or expired.");
        await RecheckStepLocalAsync(plan, claim.StepIndex, ct);
        var rows = await ExecutionRowsAsync(owner, ct);
        if (claim.StepIndex < 0 || claim.StepIndex >= rows.Length ||
            rows[claim.StepIndex].State != "sending" ||
            rows[claim.StepIndex].AttemptId != claim.AttemptId ||
            rows[claim.StepIndex].PlanFingerprint != plan.PlanFingerprint ||
            rows[claim.StepIndex].StepFingerprint != fingerprint ||
            rows.Take(claim.StepIndex).Any(r => r.State != "succeeded") ||
            (plan.Steps[claim.StepIndex].ParentStepIndex is int parent &&
                (parent < 0 || parent >= claim.StepIndex || rows[parent].ResultIssueId != claim.DurableParentIssueId)) ||
            owner.ExpiresAtUtc <= DateTime.UtcNow)
            throw new RequestFailureException(409, "Jira sending authorization changed.");
        await tx.CommitAsync(ct);
    }

    private static JiraApiClient.MutationOutcome NormalizeOutcome(JiraMutationStep step,
        JiraApiClient.MutationOutcome outcome)
    {
        static bool NumericId(string? v) => v is { Length: > 0 and <= 64 } && v.All(char.IsAsciiDigit);
        if (outcome.State is "rejected" or "notSent" or "unknown")
            return new(outcome.State, outcome.HttpStatus);
        if (outcome.State != "succeeded")
            return new("unknown", outcome.HttpStatus);
        if (!NumericId(outcome.IssueId) || outcome.IssueKey is not { Length: > 0 and <= 64 } ||
            (step.Operation == "comment" && !NumericId(outcome.CommentId)) ||
            (step.Operation is not ("create" or "createSubtask") &&
                (outcome.IssueId != step.TargetIssueId || outcome.IssueKey != step.TargetIssueKey)))
            return new("unknown", outcome.HttpStatus);
        return outcome;
    }

    private async Task PersistOutcomeAsync(ExecutionClaim claim, string fingerprint,
        JiraApiClient.MutationOutcome outcome, CancellationToken ct)
    {
        var plan = claim.Plan;
        var scope = plan.Authority;
        await using var tx = await db.Database.BeginTransactionAsync(IsolationLevel.Serializable, ct);
        var now = DateTime.UtcNow;
        var attemptRows = db.Set<JiraExecutionStep>().Where(r =>
            r.PreviewId == plan.PreviewId && r.Revision == plan.ConfirmedRevision &&
            r.StepIndex == claim.StepIndex && r.AttemptId == claim.AttemptId &&
            r.PlanFingerprint == plan.PlanFingerprint && r.StepFingerprint == fingerprint);
        var recorded = await attemptRows.AsNoTracking().SingleOrDefaultAsync(ct)
            ?? throw new RequestFailureException(409, "Jira attempt outcome requires reconciliation.");

        // A slow but valid response can race stale-sending recovery. Only
        // positive evidence may resolve unknown. Never turn uncertainty into
        // a retryable failure or overwrite an independently reconciled result.
        if (recorded.State == "succeeded")
        {
            if (outcome.State == "unknown" || (outcome.State == "succeeded" &&
                recorded.ResultIssueId == outcome.IssueId && recorded.ResultIssueKey == outcome.IssueKey &&
                recorded.ResultCommentId == outcome.CommentId))
            {
                await tx.CommitAsync(ct);
                return;
            }
            throw new RequestFailureException(409, "Jira outcome conflicts with a recorded success.");
        }
        if (recorded.State == "unknown" && outcome.State == "unknown")
        {
            await tx.CommitAsync(ct);
            return;
        }
        if (recorded.State != "sending" && !(recorded.State == "unknown" && outcome.State == "succeeded"))
            throw new RequestFailureException(409, "Jira attempt outcome requires reconciliation.");
        var affected = await attemptRows.Where(r => r.State == recorded.State)
            .ExecuteUpdateAsync(set => set
                .SetProperty(r => r.State, outcome.State)
                .SetProperty(r => r.CompletedAtUtc, (DateTime?)now)
                .SetProperty(r => r.HttpStatus, outcome.HttpStatus)
                .SetProperty(r => r.ResultIssueId, outcome.IssueId)
                .SetProperty(r => r.ResultIssueKey, outcome.IssueKey)
                .SetProperty(r => r.ResultCommentId, outcome.CommentId), ct);
        if (affected != 1)
            throw new RequestFailureException(409, "Jira attempt outcome requires reconciliation.");
        AuthorizationAudit.StageDelta(db, scope.CompanyId, scope.EmployeeId, "JiraPreview.RecordExecutionOutcome",
            "JiraWritePreview", plan.PreviewId.ToString("D"),
            [recorded.State, "step:" + claim.StepIndex],
            [outcome.State, "revision:" + plan.ConfirmedRevision, "step:" + claim.StepIndex,
                "attempt:" + claim.AttemptId.ToString("D")]);
        await db.SaveChangesAsync(ct);
        await tx.CommitAsync(ct);
    }

    // Recover only positive creation evidence. Rejected/notSent/pending are
    // never changed by reconciliation. Ambiguous non-create operations require
    // manual review. Stale sending attempts are handled separately by recovery.
    internal async Task<string> ReconcileUnknownCreationAsync(string company, string employee,
        Guid id, int revision, int stepIndex, CancellationToken ct)
    {
        var owner = await LatestAsync(company, employee, id, ct);
        if (owner.Status != "confirmed" || owner.Revision != revision || owner.ConfirmationJson is null)
            throw new RequestFailureException(409, "A confirmed Jira preview is required.");
        var scope = Scope(owner);
        var confirmation = JsonSerializer.Deserialize<StoredConfirmation>(owner.ConfirmationJson, Json);
        var actions = Plan(owner);
        if (confirmation is null || confirmation.ResolvedActions is null ||
            confirmation.ReviewedRevision != revision - 1 ||
            confirmation.ContractVersion != (RequiresElevatedConfirmation(actions) ? 3 : 2) ||
            !string.Equals(confirmation.ExplicitConfirmationText, ExplicitConfirmationText(actions), StringComparison.Ordinal))
            throw new RequestFailureException(409, "Stored Jira confirmation is unavailable.");

        // Use the immutable reviewed plan, not fresh metadata after a possibly
        // successful write. Recovery is not authorization to initiate a mutation.
        var draft = await db.Set<JiraWritePreviewRevision>().AsNoTracking().SingleOrDefaultAsync(x =>
            x.PreviewId == id && x.Revision == confirmation.ReviewedRevision &&
            x.CompanyId == company && x.EmployeeId == employee, ct);
        if (draft is null || draft.Status != "draft" || draft.ActionsJson != owner.ActionsJson ||
            draft.ScopeJson != owner.ScopeJson || draft.ExpiresAtUtc != owner.ExpiresAtUtc)
            throw new RequestFailureException(409, "Stored Jira review changed.");
        var plan = JiraMutationPlanCompiler.Compile(id, revision, scope, confirmation.ReviewFingerprint,
            actions, confirmation.ResolvedActions);
        var rows = await ExecutionRowsAsync(owner, ct);
        if (stepIndex < 0 || stepIndex >= plan.Steps.Count || rows.Length != plan.Steps.Count ||
            rows.Where((r, i) => r.StepIndex != i || r.PlanFingerprint != plan.PlanFingerprint ||
                r.StepFingerprint != StepFingerprint(plan.Steps[i])).Any())
            throw new RequestFailureException(409, "Stored Jira execution plan changed.");

        var target = rows[stepIndex];
        await using (var authorizationTx = await db.Database.BeginTransactionAsync(IsolationLevel.Serializable, ct))
        {
            await RecheckHistoricalLocalAsync(scope, ct);
            await authorizationTx.CommitAsync(ct);
        }
        if (target.State == "succeeded") return "alreadySucceeded";
        if (target.State != "unknown" || target.AttemptId is null)
            throw new RequestFailureException(409, "This Jira attempt is not ready for reconciliation.");
        var step = plan.Steps[stepIndex];
        if (step.Operation is not ("create" or "createSubtask")) return "manualReviewRequired";

        // Fail closed on revoked grants or changed personal actor/project.
        string? parentId = null;
        if (step.ParentStepIndex is int parentIndex)
        {
            if (parentIndex < 0 || parentIndex >= stepIndex || rows[parentIndex].State != "succeeded" ||
                string.IsNullOrWhiteSpace(rows[parentIndex].ResultIssueId)) return "manualReviewRequired";
            parentId = rows[parentIndex].ResultIssueId;
        }
        var targetScope = StepScope(plan, step);
        await RecheckLiveAsync(targetScope, ct);
        var observed = await jira.ObserveCreationAsync(scope, step, target, parentId, ct);
        if (observed.State != "observed") return observed.State;

        await RecheckLiveAsync(targetScope, ct);
        await using var tx = await db.Database.BeginTransactionAsync(IsolationLevel.Serializable, ct);
        var latest = await LatestAsync(company, employee, id, ct);
        if (latest.Status != "confirmed" || latest.Revision != revision ||
            latest.ConfirmationJson != owner.ConfirmationJson || latest.ActionsJson != owner.ActionsJson ||
            latest.ScopeJson != owner.ScopeJson)
            throw new RequestFailureException(409, "Stored Jira confirmation changed.");
        await RecheckStepLocalAsync(plan, stepIndex, ct);
        var latestRows = await ExecutionRowsAsync(latest, ct);
        if (latestRows.Length != rows.Length ||
            (step.ParentStepIndex is int pi && (latestRows[pi].State != "succeeded" ||
                latestRows[pi].ResultIssueId != parentId)))
            throw new RequestFailureException(409, "Stored Jira parent result changed.");
        // A late transport response or another recovery request may already
        // have resolved this exact attempt while the Jira read was running.
        var latestTarget = latestRows[stepIndex];
        if (latestTarget.AttemptId != target.AttemptId ||
            latestTarget.PlanFingerprint != target.PlanFingerprint ||
            latestTarget.StepFingerprint != target.StepFingerprint)
            throw new RequestFailureException(409, "Jira attempt identity changed. Reload.");
        if (latestTarget.State == "succeeded")
        {
            if (latestTarget.ResultIssueId != observed.IssueId || latestTarget.ResultIssueKey != observed.IssueKey)
                throw new RequestFailureException(409, "Jira reconciliation conflicts with a recorded success.");
            await tx.CommitAsync(ct);
            return "alreadySucceeded";
        }
        // A unique positive observation may resolve the same unknown attempt.
        // Preserve the actual HTTP status; no response code is invented.
        var now = DateTime.UtcNow;
        var affected = await db.Set<JiraExecutionStep>()
            .Where(r => r.PreviewId == id && r.Revision == revision && r.StepIndex == stepIndex &&
                r.State == "unknown" && r.AttemptId == target.AttemptId &&
                r.PlanFingerprint == target.PlanFingerprint && r.StepFingerprint == target.StepFingerprint)
            .ExecuteUpdateAsync(set => set
                .SetProperty(r => r.State, "succeeded")
                .SetProperty(r => r.CompletedAtUtc, (DateTime?)now)
                .SetProperty(r => r.ResultIssueId, observed.IssueId)
                .SetProperty(r => r.ResultIssueKey, observed.IssueKey), ct);
        if (affected != 1)
            throw new RequestFailureException(409, "Jira attempt outcome changed. Reload.");
        AuthorizationAudit.StageDelta(db, company, employee, "JiraPreview.ReconcileCreation",
            "JiraWritePreview", id.ToString("D"),
            ["unknown", "step:" + stepIndex],
            ["succeeded", "revision:" + revision, "step:" + stepIndex,
                "attempt:" + target.AttemptId.Value.ToString("D"), "issue:" + observed.IssueKey]);
        await db.SaveChangesAsync(ct);
        await tx.CommitAsync(ct);
        return "reconciled";
    }

    private static readonly TimeSpan RecoveryGrace = TimeSpan.FromMinutes(5);

    // Explicit owner request. Never sends a mutation, and never treats a
    // timed-out sending attempt as definitely not applied.
    public async Task<object> RecoverExecutionAsync(string company, string employee, Guid id,
        int stepIndex, JiraExecutionRecoveryRequest input, CancellationToken ct)
    {
        JiraMutationPlan? retryPlan = null;
        if (input.RearmNotSent)
            retryPlan = await BuildExecutionStepPlanAsync(company, employee, id, input.ExpectedRevision, stepIndex, ct);
        string observation;
        var executionEnabled = false;
        await using (var tx = await db.Database.BeginTransactionAsync(IsolationLevel.Serializable, ct))
        {
            var owner = await LatestAsync(company, employee, id, ct);
            if (owner.Status != "confirmed" || owner.Revision != input.ExpectedRevision)
                throw new RequestFailureException(409, "A matching confirmed Jira preview is required.");
            var scope = Scope(owner);
            executionEnabled = jira.DurableMutationDispatchReady(scope.CloudId, scope.ProjectKey);
            await RecheckHistoricalLocalAsync(scope, ct);
            var rows = await ExecutionRowsAsync(owner, ct);
            if (stepIndex < 0 || stepIndex >= rows.Length || rows[stepIndex].StepIndex != stepIndex)
                throw new RequestFailureException(404, "Staged Jira execution step not found.");
            var target = rows[stepIndex];
            var now = DateTime.UtcNow;
            if (input.RearmNotSent)
            {
                if (retryPlan is null || owner.ExpiresAtUtc <= now || target.State != "notSent" ||
                    target.AttemptId is null || rows.Length != retryPlan.Steps.Count ||
                    rows.Where((r, i) => r.StepIndex != i || r.PlanFingerprint != retryPlan.PlanFingerprint ||
                        r.StepFingerprint != StepFingerprint(retryPlan.Steps[i])).Any() ||
                    rows.Take(stepIndex).Any(r => r.State != "succeeded") ||
                    rows.Skip(stepIndex + 1).Any(r => r.State != "pending" || r.AttemptId.HasValue))
                    throw new RequestFailureException(409, "Only the next definitely unsent step may be rearmed.");
                await RecheckStepLocalAsync(retryPlan, stepIndex, ct);
                var changed = await db.Set<JiraExecutionStep>().Where(r => r.PreviewId == id &&
                    r.Revision == owner.Revision && r.StepIndex == stepIndex && r.State == "notSent" &&
                    r.AttemptId == target.AttemptId && r.PlanFingerprint == target.PlanFingerprint &&
                    r.StepFingerprint == target.StepFingerprint)
                    .ExecuteUpdateAsync(set => set.SetProperty(r => r.State, "pending")
                        .SetProperty(r => r.AttemptId, (Guid?)null)
                        .SetProperty(r => r.AttemptStartedAtUtc, (DateTime?)null)
                        .SetProperty(r => r.CompletedAtUtc, (DateTime?)null)
                        .SetProperty(r => r.HttpStatus, (int?)null), ct);
                if (changed != 1) throw new RequestFailureException(409, "Jira attempt changed. Reload.");
                observation = "rearmedNotSent";
                AuthorizationAudit.StageDelta(db, company, employee, "JiraPreview.RearmNotSent",
                    "JiraWritePreview", id.ToString("D"), ["notSent", "attempt:" + target.AttemptId.Value],
                    ["pending", "revision:" + owner.Revision, "step:" + stepIndex]);
                await db.SaveChangesAsync(ct);
            }
            else if (target.State is "claimed" or "sending")
            {
                if (target.AttemptId is null || target.AttemptStartedAtUtc is not DateTime started ||
                    started > now.Subtract(RecoveryGrace))
                    observation = "attemptStillActive";
                else
                {
                    // A claimed step cannot have sent anything: dispatch requires
                    // winning the claimed -> sending fence. Sending is ambiguous.
                    var next = target.State == "claimed" ? "notSent" : "unknown";
                    var cutoff = now.Subtract(RecoveryGrace);
                    var changed = await db.Set<JiraExecutionStep>().Where(r => r.PreviewId == id &&
                        r.Revision == owner.Revision && r.StepIndex == stepIndex && r.State == target.State &&
                        r.AttemptId == target.AttemptId && r.AttemptStartedAtUtc <= cutoff &&
                        r.PlanFingerprint == target.PlanFingerprint && r.StepFingerprint == target.StepFingerprint)
                        .ExecuteUpdateAsync(set => set.SetProperty(r => r.State, next)
                            .SetProperty(r => r.CompletedAtUtc, (DateTime?)now), ct);
                    if (changed != 1) throw new RequestFailureException(409, "Jira attempt changed. Reload.");
                    observation = next == "notSent" ? "recoveredNotSent" : "markedUnknown";
                    AuthorizationAudit.StageDelta(db, company, employee, "JiraPreview.RecoverStaleAttempt",
                        "JiraWritePreview", id.ToString("D"), [target.State, "attempt:" + target.AttemptId.Value],
                        [next, "revision:" + owner.Revision, "step:" + stepIndex]);
                    await db.SaveChangesAsync(ct);
                }
            }
            else observation = target.State == "unknown" ? "reconcile" : "noChange";
            await tx.CommitAsync(ct);
        }
        if (observation is "markedUnknown" or "reconcile")
            observation = await ReconcileUnknownCreationAsync(company, employee, id,
                input.ExpectedRevision, stepIndex, ct);
        return new { contractVersion = 1, previewId = id, revision = input.ExpectedRevision,
            stepIndex, observation, executionEnabled };
    }

    // Explicit single-step execution contract. Never advance automatically.
    // Every send is still checked against the current Staging/project gate.
    public async Task<object> ExecuteStepAsync(string company, string employee, Guid id,
        int stepIndex, JiraExecutionStepRequest input, CancellationToken ct)
    {
        if (stepIndex is < 0 or >= JiraWriteOperationPolicy.MaxActionsIncludingSubtasks ||
            input.ExpectedRevision is < 2 or > 21 || input.PlanFingerprint is not { Length: 64 } ||
            !input.PlanFingerprint.All(c => char.IsAsciiDigit(c) || c is >= 'A' and <= 'F'))
            throw new RequestFailureException(400, "Invalid Jira execution request.");

        bool replay;
        await using (var tx = await db.Database.BeginTransactionAsync(IsolationLevel.Serializable, ct))
        {
            var owner = await LatestAsync(company, employee, id, ct);
            if (owner.Status != "confirmed" || owner.Revision != input.ExpectedRevision)
                throw new RequestFailureException(409, "A matching confirmed Jira preview is required.");
            var ownerScope = Scope(owner);
            if (!jira.DurableMutationDispatchReady(ownerScope.CloudId, ownerScope.ProjectKey))
                throw new RequestFailureException(503,
                    "Jira Write dispatch is disabled for this environment or project.");
            await RecheckHistoricalLocalAsync(ownerScope, ct);
            var rows = await ExecutionRowsAsync(owner, ct);
            if (stepIndex >= rows.Length || rows[stepIndex].StepIndex != stepIndex ||
                rows.Any(r => r.PlanFingerprint != input.PlanFingerprint))
                throw new RequestFailureException(409, "The staged Jira plan does not match this request.");
            // All non-pending states are read-only replays. Recovery is explicit
            // through the separate endpoint; never claim a different step.
            replay = rows[stepIndex].State != "pending" || rows[stepIndex].AttemptId.HasValue;
            await tx.CommitAsync(ct);
        }
        if (replay) return await ReadExecutionAsync(company, employee, id, ct);

        ExecutionClaim claim;
        try
        {
            claim = await ClaimExecutionStepAsync(company, employee, id, input.ExpectedRevision, stepIndex, ct);
        }
        catch (RequestFailureException ex) when (ex.StatusCode == 409)
        {
            // A concurrent caller may have won the exact same claim after the
            // first read. Return only the matching, authorized recorded step;
            // unrelated conflicts and still-pending steps remain errors.
            await using (var replayTx = await db.Database.BeginTransactionAsync(IsolationLevel.Serializable, ct))
            {
                var owner = await LatestAsync(company, employee, id, ct);
                if (owner.Status != "confirmed" || owner.Revision != input.ExpectedRevision) throw;
                await RecheckHistoricalLocalAsync(Scope(owner), ct);
                var rows = await ExecutionRowsAsync(owner, ct);
                if (stepIndex >= rows.Length || rows[stepIndex].StepIndex != stepIndex ||
                    rows.Any(r => r.PlanFingerprint != input.PlanFingerprint) ||
                    rows[stepIndex].State == "pending" || !rows[stepIndex].AttemptId.HasValue) throw;
                await replayTx.CommitAsync(ct);
            }
            return await ReadExecutionAsync(company, employee, id, ct);
        }
        if (claim.Plan.PlanFingerprint != input.PlanFingerprint)
            throw new RequestFailureException(409, "The reviewed Jira plan changed.");
        await DispatchClaimedStepAsync(claim, ct);
        return await ReadExecutionAsync(company, employee, id, ct);
    }

    public async Task<object> ReadExecutionAsync(string company, string employee, Guid id, CancellationToken ct)
    {
        var row = await LatestAsync(company, employee, id, ct);
        if (row.Status != "confirmed")
            throw new RequestFailureException(409, "A confirmed Jira preview is required.");
        var scope = Scope(row);
        // A successful delete may make full target validation impossible.
        // Return a redacted historical status only after verifying the original
        // local scope and grants; never use that fallback to execute.
        var historicalOnly = false;
        try { await RecheckLiveAsync(scope, ct); }
        catch (RequestFailureException ex) when (ex.StatusCode is 403 or 404 or 409 or 503)
        { historicalOnly = true; }
        await using var tx = await db.Database.BeginTransactionAsync(IsolationLevel.Serializable, ct);
        var latest = await LatestAsync(company, employee, id, ct);
        if (latest.Revision != row.Revision || latest.Status != "confirmed")
            throw new RequestFailureException(409, "The confirmed Jira preview changed.");
        if (historicalOnly) await RecheckHistoricalLocalAsync(scope, ct);
        else await RecheckLocalAsync(scope, ct);
        var rows = await ExecutionRowsAsync(latest, ct);
        await tx.CommitAsync(ct);
        return ExecutionResponse(latest, scope, rows, historicalOnly);
    }

    private Task<JiraExecutionStep[]> ExecutionRowsAsync(JiraWritePreviewRevision owner, CancellationToken ct) =>
        db.Set<JiraExecutionStep>().AsNoTracking()
            .Where(s => s.PreviewId == owner.PreviewId && s.Revision == owner.Revision)
            .OrderBy(s => s.StepIndex).ToArrayAsync(ct);

    private object ExecutionResponse(JiraWritePreviewRevision row, JiraWriteAuthority scope,
        JiraExecutionStep[] steps, bool historicalOnly = false) => new
    {
        contractVersion = 1, row.PreviewId, revision = row.Revision, row.ProjectId, scope.ProjectKey,
        planFingerprint = historicalOnly ? null : steps.FirstOrDefault()?.PlanFingerprint,
        historicalOnly,
        state = steps.Length == 0 ? "notStaged" : "staged",
        persisted = steps.Length != 0,
        executionEnabled = !historicalOnly && jira.DurableMutationDispatchReady(scope.CloudId, scope.ProjectKey),
        executed = steps.Length != 0 && steps.All(s => s.State == "succeeded"),
        executionState = steps.Length != 0 && steps.All(s => s.State == "succeeded") ? "succeeded" :
            steps.Any(s => s.State == "unknown") ? "requiresReconciliation" :
            steps.Any(s => s.State is "claimed" or "sending") ? "inProgress" :
            steps.Any(s => s.State is "rejected" or "notSent") ? "stopped" :
            steps.Any(s => s.State == "succeeded") ? "partiallySucceeded" : "notStarted",
        steps = steps.Select(s => new
        {
            s.StepIndex, s.ActionIndex, s.Operation, issueKey = historicalOnly ? null : s.TargetIssueKey, s.ParentStepIndex,
            s.State, s.CreatedAtUtc, s.AttemptStartedAtUtc, s.CompletedAtUtc,
            recoveryEligible = (s.State is "claimed" or "sending") && s.AttemptStartedAtUtc.HasValue &&
                s.AttemptStartedAtUtc.Value <= DateTime.UtcNow.Subtract(RecoveryGrace),
            resultIssueKey = historicalOnly ? null : s.ResultIssueKey,
            resultCommentId = historicalOnly ? null : s.ResultCommentId, s.HttpStatus
        })
    };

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
            totalActionsIncludingSubtasks = TotalActions(actions),
            requiresExplicitBulkOrDestructiveConfirmation = JiraWriteOperationPolicy.RequiresExplicitBulkOrDestructiveConfirmation(
                actions.Select(a => a.GetProperty("operation").GetString()!).ToArray()),
            confirmationRequired = true, persisted = true, executionEnabled = false
        };
}
