using System.Data;
using System.Net;
using System.Security.Cryptography;
using System.Text.Json;
using System.Text.RegularExpressions;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.Hosting;
using Microsoft.Extensions.Options;
using SynTrace.Application.Contracts;
using SynTrace.Application.Contracts.Meetings;
using SynTrace.Application.Exceptions;
using SynTrace.Domain.Enums;
using SynTrace.Domain.Entities.Jira;
using SynTrace.Application.Contracts.Authorization;
using SynTrace.Infrastructure.Services.Authorization;
using SynTrace.Infrastructure.Integrations.Jira;
using SynTrace.Infrastructure.Persistence.Context;
using SynTrace.Infrastructure.Options;
using SynTrace.Infrastructure.Services.Assistant;

namespace SynTrace.Infrastructure.Services.Meetings;

// Meeting publication retains the existing distinct meeting permission and
// company Jira connection policy. Preparation is read-only. MD-03/04 must
// replace the old in-memory publication mechanism before any Jira mutation.
public sealed class MeetingDraftPublisher(
    IMeetingGateway meetings, ICurrentTenant tenant,
    ICurrentEmployee actor, AssistantProjectAccess projectAccess, SynTraceDbContext db,
    JiraApiClient jira, JiraPreviewMetadataService metadata, EmployeePermissionReader permissionReader,
    IOptions<AiServiceOptions> aiOptions, IOptions<MeetingPublicationOptions> publicationOptions,
    IHostEnvironment environment) : IMeetingDraftPublisher
{
    private static readonly JsonSerializerOptions Json = new(JsonSerializerDefaults.Web);
    private static readonly TimeSpan RecoveryGrace = TimeSpan.FromMinutes(5);

    private bool PublicationDispatchReady() =>
        MeetingPublicationDispatchGate.IsConfigured(aiOptions.Value, publicationOptions.Value, environment);

    private bool PublicationDispatchReady(string? jiraProjectKey) =>
        MeetingPublicationDispatchGate.IsEnabled(aiOptions.Value, publicationOptions.Value, environment, jiraProjectKey);
    private sealed record Draft(string ItemId, string Title, string? Description, string[] Acceptance,
        MeetingPublicationSubtask[] Subtasks, string Label, int Revision);
    private sealed record Scope(string CompanyId, string EmployeeId, string MeetingProject,
        string JiraProjectId, string JiraProjectKey, string ConnectionId, string CloudId, string JiraAccountId);
    private sealed record ReviewedDraft(Scope Scope, Draft Draft);

    private sealed record PreparedPublication(MeetingPublicationPreparation Response, ReviewedDraft Reviewed,
        string PayloadJson, MeetingSubtaskAssigneeSelection[] Assignees);

    private static bool ValidAccount(string? value) => value is { Length: > 0 and <= 255 } &&
        !value.Any(c => char.IsControl(c) || char.IsWhiteSpace(c));

    private static MeetingSubtaskAssigneeSelection[] SelectedAssignees(MeetingPublicationRequest request) =>
        (request.AssigneeChoices ?? []).Where(c => c.AccountId is not null)
            .Select(c => new MeetingSubtaskAssigneeSelection(c.Ordinal, c.AccountId!))
            .OrderBy(c => c.Ordinal).ToArray();

    private async Task RequireAssignPermissionAsync(Scope scope, CancellationToken ct)
    {
        try
        {
            using var response = await jira.SendAsync(scope.ConnectionId, HttpMethod.Get,
                "/rest/api/3/mypermissions?projectId=" + Uri.EscapeDataString(scope.JiraProjectId) +
                "&permissions=ASSIGN_ISSUES", cancellationToken: ct);
            if (response is null || !response.RootElement.TryGetProperty("permissions", out var grants) ||
                grants.ValueKind != JsonValueKind.Object || !grants.TryGetProperty("ASSIGN_ISSUES", out var grant) ||
                grant.ValueKind != JsonValueKind.Object || !grant.TryGetProperty("havePermission", out var flag) ||
                flag.ValueKind != JsonValueKind.True)
                throw new RequestFailureException(403, "The company Jira account cannot assign issues in this project.");
        }
        catch (HttpRequestException ex) when (ex.StatusCode == HttpStatusCode.Unauthorized)
        { throw new RequestFailureException(409, "Reconnect the company Jira account."); }
        catch (HttpRequestException ex) when (ex.StatusCode is HttpStatusCode.Forbidden or HttpStatusCode.NotFound)
        { throw new RequestFailureException(403, "Jira assignment permission is unavailable."); }
        catch (HttpRequestException) { throw new RequestFailureException(503, "Jira assignment validation is unavailable."); }
        catch (InvalidOperationException) { throw new RequestFailureException(409, "The company Jira connection changed."); }
        catch (CryptographicException) { throw new RequestFailureException(409, "Reconnect the company Jira account."); }
        catch (JsonException) { throw new RequestFailureException(503, "Invalid Jira assignment permission response."); }
    }

    private async Task<MeetingSubtaskAssigneeOptions[]> ResolveAssigneesAsync(Scope scope, Draft draft,
        MeetingPublicationRequest request, JiraMetadataField[] fields, List<MeetingPublicationBlocker> blockers,
        CancellationToken ct)
    {
        var choices = (request.AssigneeChoices ?? []).ToDictionary(c => c.Ordinal);
        if (choices.Keys.Any(i => i >= draft.Subtasks.Length))
            throw new RequestFailureException(400, "Unknown subtask ordinal.");
        var options = new List<MeetingSubtaskAssigneeOptions>();
        var required = fields.Any(f => f.Key == "assignee" && f.Required && !f.HasDefaultValue);
        var writable = fields.Any(f => f.Key == "assignee" && f.CanSet);
        if (draft.Subtasks.Any(c => c.Assignee is not null) || required || choices.Count != 0)
            await RequireAssignPermissionAsync(scope, ct);
        // Do not infer a unique account from a display name, even for one result.
        foreach (var child in draft.Subtasks)
        {
            var choice = choices.GetValueOrDefault(child.Ordinal);
            if (child.Assignee is null && choice is null && !required) continue;
            if (!writable)
            {
                blockers.Add(new("createFieldNotSettable", "assignee", "ordinal:" + child.Ordinal));
                continue;
            }
            var search = choice?.Search ?? child.Assignee;
            var start = choice?.StartAt ?? 0;
            var account = choice?.AccountId;
            // Explicit empty search is not a user-directory dump. Ask for a query.
            var found = account is not null || !string.IsNullOrWhiteSpace(search)
                ? await metadata.ReadMeetingAssignableUsersAsync(scope.ConnectionId, scope.JiraProjectId,
                    account, search, start, ct) : [];
            var selected = account is not null && found.Any(u => u.Id == account) ? account : null;
            if (account is not null && selected is null)
                blockers.Add(new("assigneeNotCurrentlyAssignable", "assignee", "ordinal:" + child.Ordinal));
            else if (selected is null && (child.Assignee is not null || required || choice is not null))
                blockers.Add(new("subtaskAssigneeResolutionRequired", "assignee", "ordinal:" + child.Ordinal));
            options.Add(new(child.Ordinal, child.Assignee, selected,
                found.Select(u => new MeetingAssigneeOption(u.Id, u.Name)).ToArray(),
                account is null && !string.IsNullOrWhiteSpace(search) && start + 50 < 1000 ? start + 50 : null,
                account is null));
        }
        return options.ToArray();
    }

    public async Task<MeetingPublicationPreparation> PrepareAsync(string meetingId, string draftId,
        MeetingPublicationRequest input, CancellationToken ct) =>
        (await PrepareCoreAsync(meetingId, draftId, input, ct)).Response;

    private async Task<PreparedPublication> PrepareCoreAsync(string meetingId, string draftId,
        MeetingPublicationRequest input, CancellationToken ct)
    {
        ValidateRequest(meetingId, draftId, input);
        var initial = await ReadReviewedDraftAsync(meetingId, draftId, input.ExpectedRevision!.Value, ct);
        var scope = initial.Scope;
        using var deadline = CancellationTokenSource.CreateLinkedTokenSource(ct);
        deadline.CancelAfter(TimeSpan.FromMinutes(3));
        await VerifyProviderAsync(scope, deadline.Token);
        var selected = SelectedAssignees(input);
        var resolved = await metadata.ResolveMeetingCreateAsync(scope.ConnectionId, scope.JiraProjectId,
            input.ParentIssueTypeId, input.SubtaskIssueTypeId, initial.Draft.Subtasks.Length != 0, deadline.Token,
            allChildrenAssigned: selected.Length == initial.Draft.Subtasks.Length,
            allChildrenHaveTags: initial.Draft.Subtasks.All(s => s.Tag is not null));
        var blockers = resolved.Blockers.Select(b => new MeetingPublicationBlocker(b.Code, b.Field, b.Detail)).ToList();
        if ((input.AssigneeChoices ?? []).Any(c => c.Ordinal >= initial.Draft.Subtasks.Length))
            throw new RequestFailureException(400, "Unknown subtask ordinal.");
        var assigneeOptions = resolved.SubtaskId is null ? [] :
            await ResolveAssigneesAsync(scope, initial.Draft, input, resolved.SubtaskFields, blockers, deadline.Token);
        if (initial.Draft.Subtasks.Any(s => s.Tag is not null) &&
            !resolved.SubtaskFields.Any(f => f.Key == "description" && f.CanSet))
            blockers.Add(new("createFieldNotSettable", "description", "subtask tag"));

        var current = await ReadReviewedDraftAsync(meetingId, draftId, input.ExpectedRevision.Value, deadline.Token);
        if (Digest(initial) != Digest(current))
            throw new RequestFailureException(409, "The approved draft or Jira mapping changed. Review again.");
        await VerifyProviderAsync(scope, deadline.Token);
        var final = await ReadReviewedDraftAsync(meetingId, draftId, input.ExpectedRevision.Value, deadline.Token);
        if (Digest(initial) != Digest(final))
            throw new RequestFailureException(409, "The approved draft or Jira mapping changed. Review again.");

        // The hash binds exact approved content, stable child ordinals, source,
        // revision, actor, site, project, selected issue types and field metadata.
        // RequestId is a separate idempotency identifier; MD-03 will persist
        // the logical draft identity and reject reused IDs with changed payloads.
        var payload = new
        {
            version = 2, meetingId, draftId, reviewed = initial,
            resolved.ParentId, resolved.SubtaskId, resolved.ParentFields, resolved.SubtaskFields,
            assignees = selected
        };
        var fingerprint = blockers.Count == 0 ? Digest(payload) : null;
        if (input.PayloadFingerprint is not null && input.PayloadFingerprint != fingerprint)
            throw new RequestFailureException(409, "The publication payload changed. Prepare it again.");

        var draft = initial.Draft;
        var response = new MeetingPublicationPreparation(1, meetingId, draftId, draft.Revision, input.RequestId!.Value, scope.JiraProjectKey,
            draft.Title, draft.Description, draft.Acceptance, draft.Subtasks,
            resolved.ParentId, resolved.SubtaskId,
            resolved.ParentChoices.Select(t => new MeetingPublicationIssueType(t.Id, t.Name)).ToArray(),
            resolved.SubtaskChoices.Select(t => new MeetingPublicationIssueType(t.Id, t.Name)).ToArray(),
            blockers, fingerprint, blockers.Count == 0, PublicationDispatchReady(scope.JiraProjectKey), false, assigneeOptions);
        return new(response, initial, JsonSerializer.Serialize(payload, Json), selected);
    }

    // The public publish command always refers to step zero. Replaying it
    // can never advance a batch or create another parent.
    public Task<MeetingPublicationStatus> PublishAsync(string meetingId, string draftId,
        MeetingPublicationRequest input, CancellationToken ct) =>
        ExecuteStepAsync(meetingId, draftId, 0, input, ct);

    public async Task<MeetingPublicationStatus> ExecuteStepAsync(string meetingId, string draftId,
        int stepIndex, MeetingPublicationRequest input, CancellationToken ct)
    {
        ValidateRequest(meetingId, draftId, input);
        await RequirePublishPermissionAsync(tenant.CompanyId, actor.EmployeeId, ct);
        if (input.PayloadFingerprint is null || stepIndex is < 0 or > 50)
            throw new RequestFailureException(400, "Prepare and stage the publication payload first.");
        if (!PublicationDispatchReady())
            throw new RequestFailureException(503, "Meeting publication dispatch is disabled pending security validation.");

        bool replay;
        await using (var tx = await db.Database.BeginTransactionAsync(IsolationLevel.Serializable, ct))
        {
            var row = await FindPublicationAsync(tenant.CompanyId, meetingId, draftId, ct)
                ?? throw new RequestFailureException(404, "Meeting publication not found.");
            await RecheckLedgerScopeAsync(row, ct);
            if (!PublicationDispatchReady(row.JiraProjectKey))
                throw new RequestFailureException(503, "Meeting publication dispatch is disabled for this Jira project.");
            MatchRequest(row, input);
            var steps = await ReadStepsAsync(row.Id, ct);
            VerifyStoredPlan(row, steps);
            if (stepIndex >= steps.Length)
                throw new RequestFailureException(404, "Publication step not found.");
            replay = steps[stepIndex].State != "pending" || steps[stepIndex].AttemptId.HasValue;
            await tx.CommitAsync(ct);
            if (replay) return Status(row, steps);
        }
        // Claims and dispatch recheck all grants, reservation and the exact
        // attempt. A concurrent loser can only read the same recorded step.
        Guid attempt;
        try
        {
            attempt = await ClaimStepAsync(meetingId, draftId, stepIndex, input, ct);
        }
        catch (RequestFailureException ex) when (ex.StatusCode == 409)
        {
            await using var replayTx = await db.Database.BeginTransactionAsync(IsolationLevel.Serializable, ct);
            var row = await FindPublicationAsync(tenant.CompanyId, meetingId, draftId, ct)
                ?? throw new RequestFailureException(404, "Meeting publication not found.");
            await RecheckLedgerScopeAsync(row, ct);
            MatchRequest(row, input);
            var steps = await ReadStepsAsync(row.Id, ct);
            VerifyStoredPlan(row, steps);
            if (stepIndex >= steps.Length || steps[stepIndex].State == "pending" ||
                !steps[stepIndex].AttemptId.HasValue) throw;
            await replayTx.CommitAsync(ct);
            return Status(row, steps);
        }
        await DispatchClaimedStepAsync(meetingId, draftId, stepIndex, attempt, input, ct);
        return await ReadStatusAsync(meetingId, draftId, ct);
    }

    private static MeetingPublicationIssueResult[] CompletedIssues(MeetingPublication row,
        MeetingPublicationStep[] steps)
    {
        VerifyStoredPlan(row, steps);
        if (steps.Length == 0 || steps.Any(s => s.State != "succeeded" || !s.AttemptId.HasValue ||
            !NumericId(s.ResultIssueId) || s.ResultIssueKey is not { Length: > 0 and <= 64 } ||
            !s.ResultIssueKey.StartsWith(row.JiraProjectKey + "-", StringComparison.Ordinal) ||
            s.ResultIssueKey.Length <= row.JiraProjectKey.Length + 1 ||
            !s.ResultIssueKey[(row.JiraProjectKey.Length + 1)..].All(char.IsAsciiDigit)) ||
            steps.Select(s => s.ResultIssueId).Distinct(StringComparer.Ordinal).Count() != steps.Length ||
            steps.Select(s => s.ResultIssueKey).Distinct(StringComparer.Ordinal).Count() != steps.Length)
            throw new RequestFailureException(409, "All publication steps need verified successful results before completion.");
        return steps.Select(s => new MeetingPublicationIssueResult(s.StepIndex,
            s.ResultIssueId!, s.ResultIssueKey!)).ToArray();
    }

    public async Task<MeetingPublicationStatus> CompleteAsync(string meetingId, string draftId,
        MeetingPublicationRequest input, CancellationToken ct)
    {
        ValidateRequest(meetingId, draftId, input);
        if (input.PayloadFingerprint is null)
            throw new RequestFailureException(400, "A matching publication fingerprint is required.");
        MeetingPublication original;
        MeetingPublicationIssueResult[] issues;
        await using (var readTx = await db.Database.BeginTransactionAsync(IsolationLevel.Serializable, ct))
        {
            original = await FindPublicationAsync(tenant.CompanyId, meetingId, draftId, ct)
                ?? throw new RequestFailureException(404, "Meeting publication not found.");
            await RecheckLedgerScopeAsync(original, ct);
            MatchRequest(original, input);
            var steps = await ReadStepsAsync(original.Id, ct);
            issues = CompletedIssues(original, steps);
            await readTx.CommitAsync(ct);
            if (original.State == "completed") return Status(original, steps);
        }
        // All Jira effects are already recorded; no mutation is dispatched.
        // The AI must finalize the SAME reservation idempotently, including
        // if its prior acknowledgement was lost before SQL could record it.
        await RecheckLedgerScopeAsync(original, ct);
        await meetings.CompletePublicationAsync(meetingId, draftId, new(
            original.MeetingProject, original.ItemId, original.Id, original.ApprovedRevision,
            original.PayloadFingerprint, original.JiraProjectId, original.JiraProjectKey,
            original.CloudId, issues), ct);

        // Persist historical acknowledgement independently of request abort.
        using var deadline = new CancellationTokenSource(TimeSpan.FromSeconds(20));
        var token = deadline.Token;
        await using (var writeTx = await db.Database.BeginTransactionAsync(IsolationLevel.Serializable, token))
        {
            var latest = await FindPublicationAsync(original.CompanyId, meetingId, draftId, token)
                ?? throw new RequestFailureException(404, "Meeting publication not found.");
            MatchRequest(latest, input);
            var current = await ReadStepsAsync(latest.Id, token);
            if (latest.Id != original.Id || latest.PayloadJson != original.PayloadJson ||
                LedgerScope(latest) != LedgerScope(original) ||
                Digest(CompletedIssues(latest, current)) != Digest(issues))
                throw new RequestFailureException(409, "Publication completion results changed.");
            if (latest.State != "completed")
            {
                var changed = await db.Set<MeetingPublication>().Where(p => p.Id == original.Id &&
                    p.CompanyId == original.CompanyId && p.PayloadFingerprint == original.PayloadFingerprint &&
                    p.State == latest.State).ExecuteUpdateAsync(set => set.SetProperty(p => p.State, "completed"), token);
                if (changed != 1)
                    throw new RequestFailureException(409, "Publication completion changed. Reload.");
                AuthorizationAudit.StageDelta(db, original.CompanyId, original.EmployeeId,
                    "MeetingPublication.Complete", "MeetingPublication", original.Id.ToString("D"),
                    [latest.State], ["completed", "revision:" + original.ApprovedRevision]);
                await db.SaveChangesAsync(token);
            }
            await writeTx.CommitAsync(token);
        }
        return await ReadStatusAsync(meetingId, draftId, ct);
    }

    private async Task RequirePublishPermissionAsync(string company, string employee, CancellationToken ct)
    {
        // The normal request permission service caches a snapshot; publication
        // must reload the SQL grants on every authorization fence.
        var snapshot = await permissionReader.LoadAsync(company, employee, ct);
        if (snapshot is null || !snapshot.Allows(MeetingPermission.ReadApproved) ||
            !snapshot.Allows(MeetingPermission.PublishJiraTasks))
            throw new RequestFailureException(403, "Meeting publication permission is required.");
        if (!await db.Companies.AsNoTracking().AnyAsync(c => c.CompanyId == company &&
                c.SuspendedAtUtc == null, ct))
            throw new RequestFailureException(403, "Organization integration is unavailable.");
    }

    // A draft has one logical publication across revisions, request IDs,
    // and employees. Never create a second parent merely by changing the revision.
    private static string LogicalKey(string company, string draft) => Digest(new { company, draft });
    private static string RequestKey(string company, Guid request) => Digest(new { company, request });

    private async Task<MeetingPublication?> FindPublicationAsync(string company, string meetingId,
        string draftId, CancellationToken ct)
    {
        var key = LogicalKey(company, draftId);
        var row = await db.Set<MeetingPublication>().AsNoTracking().SingleOrDefaultAsync(x =>
            x.LogicalKey == key && x.CompanyId == company, ct);
        if (row is not null && (row.CompanyId != company || row.MeetingId != meetingId || row.DraftId != draftId))
            throw new RequestFailureException(409, "The draft already has a different publication identity.");
        return row;
    }

    private async Task RecheckLedgerScopeAsync(MeetingPublication row, CancellationToken ct)
    {
        if (row.CompanyId != tenant.CompanyId || row.EmployeeId != actor.EmployeeId)
            throw new RequestFailureException(404, "Meeting publication not found.");
        await RequirePublishPermissionAsync(row.CompanyId, row.EmployeeId, ct);
        var snapshot = await permissionReader.LoadAsync(row.CompanyId, row.EmployeeId, ct);
        if (snapshot is null) throw new RequestFailureException(403, "Meeting publication access changed.");
        var all = snapshot.Allows(PermissionKeys.Projects.AccessAll);
        var projects = db.Projects.IgnoreQueryFilters().AsNoTracking().Where(p => p.CompanyId == row.CompanyId &&
            (all || p.EmployeeProjects.Any(m => m.CompanyId == row.CompanyId && m.EmployeeId == row.EmployeeId)));
        var mapping = await db.JiraProjects.IgnoreQueryFilters().AsNoTracking().SingleOrDefaultAsync(p =>
            p.CompanyId == row.CompanyId && p.ExternalId == row.JiraProjectId && p.Key == row.JiraProjectKey, ct);
        if (mapping is null || mapping.CompanyId != row.CompanyId || mapping.ExternalId != row.JiraProjectId ||
            mapping.Key != row.JiraProjectKey ||
            !(row.MeetingProject == row.JiraProjectKey
                ? all || await projects.AnyAsync(p => p.JiraProjectId == mapping.Id, ct)
                : await projects.AnyAsync(p => p.ProjectId == row.MeetingProject && p.JiraProjectId == mapping.Id, ct)))
            throw new RequestFailureException(403, "Meeting publication project access changed.");
        if (!await db.JiraConnections.AsNoTracking().AnyAsync(c => c.Id == row.ConnectionId &&
            c.CompanyId == row.CompanyId && c.CloudId == row.CloudId && c.JiraAccountId == row.JiraAccountId &&
            c.status && c.JiraConnectionType == JiraConnectionType.Company && c.LastSyncedAt != null &&
            c.EncryptedAccessToken != "", ct))
            throw new RequestFailureException(409, "Meeting publication Jira connection changed.");
    }

    private static void MatchRequest(MeetingPublication row, MeetingPublicationRequest input)
    {
        if (input.AssigneeChoices is not null)
        {
            using var doc = JsonDocument.Parse(row.PayloadJson);
            if (!doc.RootElement.TryGetProperty("assignees", out var assignees) ||
                Digest(SelectedAssignees(input)) != Digest(assignees.Deserialize<MeetingSubtaskAssigneeSelection[]>(Json)))
                throw new RequestFailureException(409, "Publication assignee choices changed.");
        }
        if (row.RequestId != input.RequestId || row.ApprovedRevision != input.ExpectedRevision ||
            row.PayloadFingerprint != input.PayloadFingerprint ||
            (input.ParentIssueTypeId is not null && row.ParentIssueTypeId != input.ParentIssueTypeId) ||
            (input.SubtaskIssueTypeId is not null && row.SubtaskIssueTypeId != input.SubtaskIssueTypeId))
            throw new RequestFailureException(409, "This draft already has a different publication plan. Reload status.");
    }

    public async Task<MeetingPublicationStatus> StageAsync(string meetingId, string draftId,
        MeetingPublicationRequest input, CancellationToken ct)
    {
        ValidateRequest(meetingId, draftId, input);
        await RequirePublishPermissionAsync(tenant.CompanyId, actor.EmployeeId, ct);
        if (input.PayloadFingerprint is null)
            throw new RequestFailureException(400, "Prepare and review the publication payload first.");

        var existing = await FindPublicationAsync(tenant.CompanyId, meetingId, draftId, ct);
        if (existing is not null)
        {
            await RecheckLedgerScopeAsync(existing, ct);
            MatchRequest(existing, input);
            return await ReadStatusAsync(meetingId, draftId, ct);
        }

        var prepared = await PrepareCoreAsync(meetingId, draftId, input, ct);
        var review = prepared.Response;
        if (!review.ReadyForStaging || review.PayloadFingerprint != input.PayloadFingerprint ||
            review.ParentIssueTypeId is null)
            throw new RequestFailureException(409, "Publication preparation is incomplete.");
        var scope = prepared.Reviewed.Scope;
        var draft = prepared.Reviewed.Draft;
        var now = DateTime.UtcNow;
        var row = new MeetingPublication
        {
            Id = Guid.NewGuid(), LogicalKey = LogicalKey(scope.CompanyId, draftId),
            RequestKey = RequestKey(scope.CompanyId, input.RequestId!.Value),
            CompanyId = scope.CompanyId, EmployeeId = scope.EmployeeId, MeetingId = meetingId,
            DraftId = draftId, ItemId = draft.ItemId, MeetingProject = scope.MeetingProject,
            JiraProjectId = scope.JiraProjectId, JiraProjectKey = scope.JiraProjectKey,
            ConnectionId = scope.ConnectionId, CloudId = scope.CloudId, JiraAccountId = scope.JiraAccountId,
            ApprovedRevision = draft.Revision, RequestId = input.RequestId.Value,
            PayloadFingerprint = review.PayloadFingerprint!, PayloadJson = prepared.PayloadJson,
            ParentIssueTypeId = review.ParentIssueTypeId, SubtaskIssueTypeId = review.SubtaskIssueTypeId,
            CreatedAtUtc = now, State = "staged"
        };
        // The immutable per-step content is derived only from the reviewed draft.
        // Each ordinal is independent, even for identical child titles.
        var steps = new List<MeetingPublicationStep>();
        void AddStep(int index, int? parent, object payload)
        {
            var marker = "syntrace-meeting-" + row.Id.ToString("N") + "-" + index;
            var json = JsonSerializer.Serialize(payload, Json);
            steps.Add(new MeetingPublicationStep
            {
                PublicationId = row.Id, StepIndex = index, ParentStepIndex = parent,
                Operation = parent is null ? "create" : "createSubtask", PayloadJson = json,
                StepFingerprint = StepDigest(row.PayloadFingerprint, index, parent, marker, json),
                CorrelationMarker = marker, State = "pending", CreatedAtUtc = now
            });
        }
        AddStep(0, null, new { draft.Title, draft.Description, draft.Acceptance,
            issueTypeId = row.ParentIssueTypeId, labels = new[] { "from-meeting", draft.Label } });
        foreach (var child in draft.Subtasks)
            AddStep(child.Ordinal + 1, 0, new { child.Ordinal, child.Title, child.Tag, child.Assignee,
                assigneeAccountId = prepared.Assignees.SingleOrDefault(a => a.Ordinal == child.Ordinal)?.AccountId,
                issueTypeId = row.SubtaskIssueTypeId, labels = new[] { "from-meeting" } });

        await using var tx = await db.Database.BeginTransactionAsync(IsolationLevel.Serializable, ct);
        await RecheckLedgerScopeAsync(row, ct);
        // No HTTP inside this transaction. Cross-service draft reservation is
        // still required before any dispatch; staging is not remote execution.
        var latest = await FindPublicationAsync(scope.CompanyId, meetingId, draftId, ct);
        if (latest is not null)
        {
            await RecheckLedgerScopeAsync(latest, ct);
            MatchRequest(latest, input);
            var previous = await ReadStepsAsync(latest.Id, ct);
            await tx.CommitAsync(ct);
            return Status(latest, previous);
        }
        if (await db.Set<MeetingPublication>().AnyAsync(x => x.RequestKey == row.RequestKey, ct))
            throw new RequestFailureException(409, "The publication request ID is already in use.");
        db.Set<MeetingPublication>().Add(row);
        db.Set<MeetingPublicationStep>().AddRange(steps);
        AuthorizationAudit.StageDelta(db, row.CompanyId, row.EmployeeId, "MeetingPublication.Stage",
            "MeetingPublication", row.Id.ToString("D"), [], ["staged", "revision:" + row.ApprovedRevision]);
        try { await db.SaveChangesAsync(ct); await tx.CommitAsync(ct); }
        catch (DbUpdateException ex) when (ex.GetBaseException() is Microsoft.Data.SqlClient.SqlException
            { Number: 2601 or 2627 or 1205 })
        { throw new RequestFailureException(409, "Publication staging changed. Reload status."); }
        return Status(row, steps.ToArray());
    }

    private static string StepDigest(string plan, int index, int? parent, string marker, string payloadJson) =>
        Digest(new { plan, index, parent, marker, payloadJson });

    private Task<MeetingPublicationStep[]> ReadStepsAsync(Guid publicationId, CancellationToken ct) =>
        db.Set<MeetingPublicationStep>().AsNoTracking().Where(x => x.PublicationId == publicationId)
            .OrderBy(x => x.StepIndex).ToArrayAsync(ct);

    public async Task<MeetingPublicationStatus> ReadStatusAsync(string meetingId, string draftId, CancellationToken ct)
    {
        if (!ValidIdentifier(meetingId) || !ValidIdentifier(draftId))
            throw new RequestFailureException(400, "Invalid meeting publication identity.");
        await using var tx = await db.Database.BeginTransactionAsync(IsolationLevel.Serializable, ct);
        var row = await FindPublicationAsync(tenant.CompanyId, meetingId, draftId, ct)
            ?? throw new RequestFailureException(404, "Meeting publication not found.");
        await RecheckLedgerScopeAsync(row, ct);
        var steps = await ReadStepsAsync(row.Id, ct);
        VerifyStoredPlan(row, steps);
        await tx.CommitAsync(ct);
        // No payload, connection IDs, fingerprints of individual steps or
        // provider credentials leave this status endpoint.
        return Status(row, steps);
    }

    private MeetingPublicationStatus Status(MeetingPublication row, MeetingPublicationStep[] steps)
    {
        var parent = steps.SingleOrDefault(s => s.StepIndex == 0);
        var complete = steps.Length != 0 && steps.All(s => s.State == "succeeded");
        if (complete) CompletedIssues(row, steps);
        var synced = complete && row.State == "completed";
        var state = complete ? (synced ? "completed" : "completionPending") :
            steps.Any(s => s.State == "unknown") ? "outcomeUnknown" :
            steps.Any(s => s.State is "claimed" or "sending") ? "inProgress" :
            steps.Any(s => s.State == "succeeded") ? "partial" :
            steps.Any(s => s.State is "rejected" or "notSent") ? "stopped" : row.State;
        return new(1, row.Id, row.MeetingId, row.DraftId, row.ApprovedRevision, row.RequestId,
            row.PayloadFingerprint, state, PublicationDispatchReady(row.JiraProjectKey), complete,
            parent?.ResultIssueKey, steps.Where(s => s.ParentStepIndex != null && s.State == "succeeded" &&
                s.ResultIssueKey != null).Select(s => s.ResultIssueKey!).ToArray(),
            steps.Select(s => new MeetingPublicationStepStatus(s.StepIndex, s.ParentStepIndex, s.Operation,
                s.State, s.ResultIssueKey, s.HttpStatus, s.AttemptStartedAtUtc, s.CompletedAtUtc,
                s.State == "unknown" || (s.State == "notSent" && PublicationDispatchReady(row.JiraProjectKey)) ||
                ((s.State is "claimed" or "sending") && s.AttemptStartedAtUtc.HasValue &&
                    s.AttemptStartedAtUtc.Value <= DateTime.UtcNow.Subtract(RecoveryGrace)))).ToArray(), synced);
    }

    private static Scope LedgerScope(MeetingPublication row) => new(row.CompanyId, row.EmployeeId,
        row.MeetingProject, row.JiraProjectId, row.JiraProjectKey, row.ConnectionId, row.CloudId, row.JiraAccountId);

    private sealed record StoredPlan(int Version, string MeetingId, string DraftId, ReviewedDraft Reviewed,
        string ParentId, string? SubtaskId, JiraMetadataField[] ParentFields, JiraMetadataField[] SubtaskFields,
        MeetingSubtaskAssigneeSelection[] Assignees);

    private static StoredPlan VerifyStoredPlan(MeetingPublication row, MeetingPublicationStep[] steps)
    {
        if (row.PayloadFingerprint != Convert.ToHexString(SHA256.HashData(
                System.Text.Encoding.UTF8.GetBytes(row.PayloadJson))))
            throw new RequestFailureException(409, "Stored publication payload changed.");
        StoredPlan? plan;
        try { plan = JsonSerializer.Deserialize<StoredPlan>(row.PayloadJson, Json); }
        catch (JsonException) { throw new RequestFailureException(409, "Invalid stored publication payload."); }
        if (plan is null || plan.Version != 2 || plan.MeetingId != row.MeetingId || plan.DraftId != row.DraftId ||
            plan.Reviewed is null || plan.Reviewed.Scope != LedgerScope(row) || plan.Reviewed.Draft is not { } draft ||
            draft.Revision != row.ApprovedRevision || draft.ItemId != row.ItemId ||
            plan.ParentId != row.ParentIssueTypeId || plan.SubtaskId != row.SubtaskIssueTypeId ||
            draft.Subtasks is null || draft.Acceptance is null || plan.Assignees is null ||
            plan.Assignees.Any(a => a is null || a.Ordinal < 0 || a.Ordinal >= draft.Subtasks.Length || !ValidAccount(a.AccountId)) ||
            plan.Assignees.Select(a => a.Ordinal).Distinct().Count() != plan.Assignees.Length ||
            draft.Subtasks.Any(s => s.Assignee is not null && !plan.Assignees.Any(a => a.Ordinal == s.Ordinal)) ||
            steps.Length != draft.Subtasks.Length + 1 ||
            steps.Where((s, i) => s.StepIndex != i || s.ParentStepIndex != (i == 0 ? (int?)null : 0) ||
                s.Operation != (i == 0 ? "create" : "createSubtask") ||
                s.CorrelationMarker != "syntrace-meeting-" + row.Id.ToString("N") + "-" + i ||
                s.StepFingerprint != StepDigest(row.PayloadFingerprint, i, s.ParentStepIndex,
                    s.CorrelationMarker, s.PayloadJson)).Any())
            throw new RequestFailureException(409, "Stored publication plan does not match its steps.");
        // Verify each step is derived from the original reviewed payload, not
        // merely from a self-consistent step hash.
        var parent = JsonSerializer.Serialize(new { draft.Title, draft.Description, draft.Acceptance,
            issueTypeId = row.ParentIssueTypeId, labels = new[] { "from-meeting", draft.Label } }, Json);
        if (steps[0].PayloadJson != parent)
            throw new RequestFailureException(409, "Stored parent payload changed.");
        for (int i = 1; i < steps.Length; i++)
        {
            var child = draft.Subtasks[i - 1];
            var payload = JsonSerializer.Serialize(new { child.Ordinal, child.Title, child.Tag, child.Assignee,
                assigneeAccountId = plan.Assignees.SingleOrDefault(a => a.Ordinal == child.Ordinal)?.AccountId,
                issueTypeId = row.SubtaskIssueTypeId, labels = new[] { "from-meeting" } }, Json);
            if (child.Ordinal != i - 1 || steps[i].PayloadJson != payload)
                throw new RequestFailureException(409, "Stored subtask payload changed.");
        }
        return plan;
    }

    private sealed record ReservedContinuation(MeetingPublication Publication, string? ParentId, string? ParentKey,
        int StepIndex, string StepState, Guid? AttemptId, string StepFingerprint);

    // Never read the mutable AI draft as if it were the original review after
    // publication starts. The SQL plan is immutable; AI must atomically hold
    // the matching reservation, including across a parent webhook.
    private async Task<ReservedContinuation> ValidateContinuationAsync(string meetingId, string draftId,
        int index, MeetingPublicationRequest request, string expectedState, Guid? expectedAttempt, CancellationToken ct)
    {
        if (!PublicationDispatchReady())
            throw new RequestFailureException(503, "Meeting publication dispatch is disabled pending reservation validation.");
        ValidateRequest(meetingId, draftId, request);
        if (index is < 0 or > 50 || request.PayloadFingerprint is null)
            throw new RequestFailureException(400, "Invalid publication continuation.");
        var row = await FindPublicationAsync(tenant.CompanyId, meetingId, draftId, ct)
            ?? throw new RequestFailureException(404, "Meeting publication not found.");
        await RecheckLedgerScopeAsync(row, ct);
        if (!PublicationDispatchReady(row.JiraProjectKey))
            throw new RequestFailureException(503, "Meeting publication dispatch is disabled for this Jira project.");
        MatchRequest(row, request);
        var steps = await ReadStepsAsync(row.Id, ct);
        var plan = VerifyStoredPlan(row, steps);
        if (index >= steps.Length || steps[index].State != expectedState ||
            (expectedState == "notSent" ? !steps[index].AttemptId.HasValue : steps[index].AttemptId != expectedAttempt) ||
            steps.Take(index).Any(s => s.State != "succeeded") ||
            steps.Skip(index + 1).Any(s => s.State != "pending" || s.AttemptId.HasValue))
            throw new RequestFailureException(409, "Publication step is not eligible for continuation.");
        var parentId = index == 0 ? null : steps[0].ResultIssueId;
        var parentKey = index == 0 ? null : steps[0].ResultIssueKey;
        if (index > 0 && (!NumericId(parentId) || string.IsNullOrWhiteSpace(parentKey)))
            throw new RequestFailureException(409, "A durable parent result is required.");

        using var deadline = CancellationTokenSource.CreateLinkedTokenSource(ct);
        deadline.CancelAfter(TimeSpan.FromMinutes(3));
        var token = deadline.Token;
        await VerifyProviderAsync(LedgerScope(row), token);
        var draft = plan.Reviewed.Draft;
        if (request.AssigneeChoices is not null && Digest(SelectedAssignees(request)) != Digest(plan.Assignees))
            throw new RequestFailureException(409, "Publication assignee choices changed.");
        var resolved = await metadata.ResolveMeetingCreateAsync(row.ConnectionId, row.JiraProjectId,
            row.ParentIssueTypeId, row.SubtaskIssueTypeId, draft.Subtasks.Length != 0, token,
            allChildrenAssigned: plan.Assignees.Length == draft.Subtasks.Length,
            allChildrenHaveTags: draft.Subtasks.All(s => s.Tag is not null));
        if (resolved.Blockers.Length != 0 || resolved.ParentId != row.ParentIssueTypeId ||
            resolved.SubtaskId != row.SubtaskIssueTypeId ||
            Digest(resolved.ParentFields) != Digest(plan.ParentFields) ||
            Digest(resolved.SubtaskFields) != Digest(plan.SubtaskFields) ||
            (plan.Assignees.Length != 0 && !resolved.SubtaskFields.Any(f => f.Key == "assignee" && f.CanSet)) ||
            (draft.Subtasks.Any(s => s.Tag is not null) &&
                !resolved.SubtaskFields.Any(f => f.Key == "description" && f.CanSet)))
            throw new RequestFailureException(409, "Publication metadata or assignee resolution changed. Review is required.");

        if (index > 0 && plan.Assignees.SingleOrDefault(a => a.Ordinal == index - 1) is { } assignment)
        {
            await RequireAssignPermissionAsync(LedgerScope(row), token);
            var users = await metadata.ReadMeetingAssignableUsersAsync(row.ConnectionId, row.JiraProjectId,
                assignment.AccountId, null, 0, token);
            if (!users.Any(u => u.Id == assignment.AccountId))
                throw new RequestFailureException(409, "The reviewed subtask assignee is no longer assignable.");
        }

        // The acknowledgement is required even after a successful reservation
        // on a previous request. No lease timeout or fallback GET can substitute.
        await RecheckLedgerScopeAsync(row, token);
        await meetings.EnsurePublicationReservationAsync(meetingId, draftId, new(
            row.MeetingProject, row.ItemId, row.Id, row.ApprovedRevision, row.PayloadFingerprint,
            row.JiraProjectId, row.JiraProjectKey, row.CloudId, draft.Title, draft.Description,
            draft.Acceptance, draft.Subtasks, draft.Label, parentId, parentKey), token);
        await VerifyProviderAsync(LedgerScope(row), token);
        await RecheckLedgerScopeAsync(row, token);
        return new(row, parentId, parentKey, index, steps[index].State,
            steps[index].AttemptId, steps[index].StepFingerprint);
    }

    private static void MatchContinuation(ReservedContinuation reservation, MeetingPublication row,
        MeetingPublicationStep[] steps, int index)
    {
        if (row.Id != reservation.Publication.Id || row.PayloadJson != reservation.Publication.PayloadJson ||
            row.PayloadFingerprint != reservation.Publication.PayloadFingerprint ||
            LedgerScope(row) != LedgerScope(reservation.Publication) ||
            index != reservation.StepIndex || index < 0 || index >= steps.Length ||
            steps[index].State != reservation.StepState || steps[index].AttemptId != reservation.AttemptId ||
            steps[index].StepFingerprint != reservation.StepFingerprint ||
            (index > 0 && (steps.Length == 0 || steps[0].State != "succeeded" ||
                steps[0].ResultIssueId != reservation.ParentId || steps[0].ResultIssueKey != reservation.ParentKey)))
            throw new RequestFailureException(409, "Publication reservation or durable parent changed.");
    }

    // Explicit recovery. One bounded provider observation per request. No
    // automatic mutation retry, no reset of an ambiguous sending attempt.
    public async Task<MeetingPublicationRecoveryResult> RecoverAsync(string meetingId, string draftId,
        int stepIndex, MeetingPublicationRecoveryRequest input, CancellationToken ct)
    {
        var request = new MeetingPublicationRequest(input.ExpectedRevision, input.RequestId,
            PayloadFingerprint: input.PayloadFingerprint);
        ValidateRequest(meetingId, draftId, request);
        if (request.PayloadFingerprint is null || stepIndex is < 0 or > 50)
            throw new RequestFailureException(400, "Invalid publication recovery request.");
        await RequirePublishPermissionAsync(tenant.CompanyId, actor.EmployeeId, ct);

        // Rearm only a definitely unsent step, and only with a fresh review of
        // the identical payload. No old revision or changed metadata override.
        ReservedContinuation? reservation = null;
        if (input.RearmNotSent)
            reservation = await ValidateContinuationAsync(meetingId, draftId, stepIndex, request, "notSent", null, ct);

        MeetingPublication row;
        MeetingPublicationStep target;
        StoredPlan plan;
        string? parentId;
        string observation;
        await using (var recoveryTx = await db.Database.BeginTransactionAsync(IsolationLevel.Serializable, ct))
        {
            row = await FindPublicationAsync(tenant.CompanyId, meetingId, draftId, ct)
                ?? throw new RequestFailureException(404, "Meeting publication not found.");
            await RecheckLedgerScopeAsync(row, ct);
            MatchRequest(row, request);
            var steps = await ReadStepsAsync(row.Id, ct);
            plan = VerifyStoredPlan(row, steps);
            if (stepIndex >= steps.Length)
                throw new RequestFailureException(404, "Publication step not found.");
            target = steps[stepIndex];
            parentId = stepIndex == 0 ? null : steps[0].ResultIssueId;
            if (stepIndex > 0 && (steps[0].State != "succeeded" || !NumericId(parentId)))
                throw new RequestFailureException(409, "A durable parent result is required.");
            var now = DateTime.UtcNow;
            if (input.RearmNotSent)
            {
                if (reservation is null)
                    throw new RequestFailureException(409, "Publication reservation is required.");
                MatchContinuation(reservation, row, steps, stepIndex);
                if (target.State != "notSent" || target.AttemptId is null ||
                    steps.Take(stepIndex).Any(s => s.State != "succeeded") ||
                    steps.Skip(stepIndex + 1).Any(s => s.State != "pending" || s.AttemptId.HasValue))
                    throw new RequestFailureException(409, "Only the next definitely unsent step can be rearmed.");
                var changed = await db.Set<MeetingPublicationStep>().Where(s => s.PublicationId == row.Id &&
                    s.StepIndex == stepIndex && s.State == "notSent" && s.AttemptId == target.AttemptId &&
                    s.StepFingerprint == target.StepFingerprint)
                    .ExecuteUpdateAsync(set => set.SetProperty(s => s.State, "pending")
                        .SetProperty(s => s.AttemptId, (Guid?)null)
                        .SetProperty(s => s.AttemptStartedAtUtc, (DateTime?)null)
                        .SetProperty(s => s.CompletedAtUtc, (DateTime?)null)
                        .SetProperty(s => s.HttpStatus, (int?)null), ct);
                if (changed != 1) throw new RequestFailureException(409, "Publication attempt changed. Reload.");
                AuditRecovery(row, target, "pending", "MeetingPublication.RearmNotSent");
                observation = "rearmedNotSent";
            }
            else if (target.State is "claimed" or "sending")
            {
                var cutoff = now.Subtract(RecoveryGrace);
                if (target.AttemptId is null || target.AttemptStartedAtUtc is not DateTime started || started > cutoff)
                    observation = "attemptStillActive";
                else
                {
                    var next = target.State == "claimed" ? "notSent" : "unknown";
                    var changed = await db.Set<MeetingPublicationStep>().Where(s => s.PublicationId == row.Id &&
                        s.StepIndex == stepIndex && s.State == target.State && s.AttemptId == target.AttemptId &&
                        s.AttemptStartedAtUtc <= cutoff && s.StepFingerprint == target.StepFingerprint)
                        .ExecuteUpdateAsync(set => set.SetProperty(s => s.State, next)
                            .SetProperty(s => s.CompletedAtUtc, (DateTime?)now), ct);
                    if (changed != 1) throw new RequestFailureException(409, "Publication attempt changed. Reload.");
                    AuditRecovery(row, target, next, "MeetingPublication.RecoverStaleAttempt");
                    observation = next == "unknown" ? "reconcile" : "recoveredNotSent";
                }
            }
            else observation = target.State == "unknown" ? "reconcile" :
                target.State == "succeeded" ? "alreadySucceeded" :
                target.State == "rejected" ? "manualReviewRequired" : "noChange";
            await db.SaveChangesAsync(ct);
            await recoveryTx.CommitAsync(ct);
        }

        if (observation == "reconcile")
        {
            // Do not require AI's draft to remain unpublished: the parent webhook
            // may already have arrived. SQL is the execution history, AI is not a lock.
            await RecheckLedgerScopeAsync(row, ct);
            await VerifyProviderAsync(LedgerScope(row), ct);
            var observed = await jira.ObserveMeetingCreationAsync(row, target, parentId,
                stepIndex == 0 ? plan.Reviewed.Draft.Label : null, ct);
            observation = observed.State;
            if (observed.State == "observed")
            {
                await VerifyProviderAsync(LedgerScope(row), ct);
                await using var outcomeTx = await db.Database.BeginTransactionAsync(IsolationLevel.Serializable, ct);
                var latest = await FindPublicationAsync(row.CompanyId, meetingId, draftId, ct)
                    ?? throw new RequestFailureException(404, "Meeting publication not found.");
                await RecheckLedgerScopeAsync(latest, ct);
                MatchRequest(latest, request);
                var current = await ReadStepsAsync(latest.Id, ct);
                VerifyStoredPlan(latest, current);
                if (latest.Id != row.Id || latest.PayloadFingerprint != row.PayloadFingerprint ||
                    latest.PayloadJson != row.PayloadJson || stepIndex >= current.Length ||
                    current[stepIndex].StepFingerprint != target.StepFingerprint ||
                    current[stepIndex].AttemptId != target.AttemptId ||
                    (stepIndex > 0 && (current[0].State != "succeeded" || current[0].ResultIssueId != parentId)))
                    throw new RequestFailureException(409, "Publication scope changed. Reload.");
                // The original response or another recovery may already have
                // recorded the same success. Never overwrite differing results.
                if (current[stepIndex].State == "succeeded")
                {
                    if (current[stepIndex].ResultIssueId != observed.IssueId ||
                        current[stepIndex].ResultIssueKey != observed.IssueKey)
                        throw new RequestFailureException(409, "Publication reconciliation conflicts with recorded success.");
                    await outcomeTx.CommitAsync(ct);
                    return new("alreadySucceeded", Status(latest, current));
                }
                var now = DateTime.UtcNow;
                var changed = await db.Set<MeetingPublicationStep>().Where(s => s.PublicationId == row.Id &&
                    s.StepIndex == stepIndex && s.State == "unknown" && s.AttemptId == target.AttemptId &&
                    s.StepFingerprint == target.StepFingerprint)
                    .ExecuteUpdateAsync(set => set.SetProperty(s => s.State, "succeeded")
                        .SetProperty(s => s.ResultIssueId, observed.IssueId)
                        .SetProperty(s => s.ResultIssueKey, observed.IssueKey)
                        .SetProperty(s => s.CompletedAtUtc, (DateTime?)now), ct);
                if (changed != 1) throw new RequestFailureException(409, "Publication attempt changed. Reload.");
                AuditRecovery(row, target, "succeeded", "MeetingPublication.ReconcileCreation", observed.IssueKey);
                await db.SaveChangesAsync(ct);
                await outcomeTx.CommitAsync(ct);
                observation = "reconciled";
            }
        }
        return new(observation, await ReadStatusAsync(meetingId, draftId, ct));
    }

    private void AuditRecovery(MeetingPublication row, MeetingPublicationStep step,
        string next, string operation, string? issueKey = null)
    {
        var after = new List<string> { next, "step:" + step.StepIndex, "revision:" + row.ApprovedRevision,
            "attempt:" + step.AttemptId };
        if (issueKey is not null) after.Add("issue:" + issueKey);
        AuthorizationAudit.StageDelta(db, row.CompanyId, row.EmployeeId, operation, "MeetingPublication",
            row.Id.ToString("D"), [step.State], after);
    }

    internal sealed class PublicationDispatchPermit(MeetingPublication publication,
        MeetingPublicationStep step, string? parentId, JsonElement body, Func<CancellationToken, Task> revalidate)
    {
        private int consumed;
        internal MeetingPublication Publication { get; } = publication;
        internal MeetingPublicationStep Step { get; } = step;
        internal string? ParentId { get; } = parentId;
        internal JsonElement Body { get; } = body;
        internal Task RevalidateAsync(CancellationToken ct) => revalidate(ct);
        internal bool TryConsume() => Interlocked.Exchange(ref consumed, 1) == 0;
    }

    // The guarded explicit-step route calls this only after a successful
    // claim. A committed sending fence is mandatory before entering transport.
    internal async Task<JiraApiClient.MutationOutcome> DispatchClaimedStepAsync(string meetingId,
        string draftId, int index, Guid attempt, MeetingPublicationRequest input, CancellationToken ct)
    {
        if (!PublicationDispatchReady()) return new("blockedPendingLedger");
        ValidateRequest(meetingId, draftId, input);
        if (attempt == Guid.Empty || index is < 0 or > 50 || input.PayloadFingerprint is null)
            throw new RequestFailureException(400, "Invalid publication attempt.");
        var reservation = await ValidateContinuationAsync(meetingId, draftId, index, input, "claimed", attempt, ct);

        MeetingPublication row;
        MeetingPublicationStep target;
        string? parentId;
        JsonElement body;
        await using (var fenceTx = await db.Database.BeginTransactionAsync(IsolationLevel.Serializable, ct))
        {
            row = await FindPublicationAsync(tenant.CompanyId, meetingId, draftId, ct)
                ?? throw new RequestFailureException(404, "Meeting publication not found.");
            await RecheckLedgerScopeAsync(row, ct);
            MatchRequest(row, input);
            var steps = await ReadStepsAsync(row.Id, ct);
            var plan = VerifyStoredPlan(row, steps);
            MatchContinuation(reservation, row, steps, index);
            if (index >= steps.Length || steps[index].State != "claimed" ||
                steps[index].AttemptId != attempt ||
                steps.Take(index).Any(s => s.State != "succeeded") ||
                steps.Skip(index + 1).Any(s => s.State != "pending" || s.AttemptId.HasValue))
                throw new RequestFailureException(409, "Publication attempt is not eligible to send.");
            target = steps[index];
            parentId = index == 0 ? null : steps[0].ResultIssueId;
            if (index > 0 && (!NumericId(parentId) || string.IsNullOrWhiteSpace(steps[0].ResultIssueKey)))
                throw new RequestFailureException(409, "A durable parent result is required.");
            body = BuildCreateBody(row, plan, target, parentId, attempt);
            var now = DateTime.UtcNow;
            var changed = await db.Set<MeetingPublicationStep>().Where(s =>
                s.PublicationId == row.Id && s.StepIndex == index && s.State == "claimed" &&
                s.AttemptId == attempt && s.StepFingerprint == target.StepFingerprint)
                .ExecuteUpdateAsync(set => set.SetProperty(s => s.State, "sending")
                    .SetProperty(s => s.AttemptStartedAtUtc, (DateTime?)now), ct);
            if (changed != 1) throw new RequestFailureException(409, "Publication attempt changed.");
            AuditRecovery(row, target, "sending", "MeetingPublication.Dispatch");
            await db.SaveChangesAsync(ct);
            await fenceTx.CommitAsync(ct);
        }

        // Never hold SQL locks across a remote write. A failed outcome save
        // leaves the durable sending fence intact for later reconciliation.
        JiraApiClient.MutationOutcome result;
        try
        {
            result = await jira.DispatchMeetingCreationOnceAsync(
                new PublicationDispatchPermit(row, target, parentId, body,
                    token => RecheckSendingFenceAsync(row, target, parentId, attempt, token)), ct);
        }
        catch (Exception)
        {
            result = new("unknown");
        }
        if (result.State == "succeeded" && (!NumericId(result.IssueId) ||
            result.IssueKey is not { Length: > 0 and <= 64 }))
            result = new("unknown", result.HttpStatus);
        if (result.State is not ("succeeded" or "unknown" or "rejected" or "notSent"))
            result = new("unknown", result.HttpStatus);
        if (result.State != "succeeded")
            result = new(result.State, result.HttpStatus);
        using var outcomeDeadline = new CancellationTokenSource(TimeSpan.FromSeconds(20));
        await RecordOutcomeAsync(row, target, attempt, result, outcomeDeadline.Token);
        return result;
    }

    // Last local authorization fence after remote preflight and before POST.
    private async Task RecheckSendingFenceAsync(MeetingPublication original, MeetingPublicationStep step,
        string? parentId, Guid attempt, CancellationToken ct)
    {
        await using var tx = await db.Database.BeginTransactionAsync(IsolationLevel.Serializable, ct);
        var row = await FindPublicationAsync(original.CompanyId, original.MeetingId, original.DraftId, ct)
            ?? throw new RequestFailureException(404, "Meeting publication not found.");
        await RecheckLedgerScopeAsync(row, ct);
        var steps = await ReadStepsAsync(row.Id, ct);
        VerifyStoredPlan(row, steps);
        if (row.Id != original.Id || row.PayloadFingerprint != original.PayloadFingerprint ||
            row.PayloadJson != original.PayloadJson || LedgerScope(row) != LedgerScope(original) ||
            step.StepIndex < 0 || step.StepIndex >= steps.Length ||
            steps[step.StepIndex].State != "sending" || steps[step.StepIndex].AttemptId != attempt ||
            steps[step.StepIndex].StepFingerprint != step.StepFingerprint ||
            steps.Take(step.StepIndex).Any(s => s.State != "succeeded") ||
            (step.StepIndex > 0 && steps[0].ResultIssueId != parentId))
            throw new RequestFailureException(409, "Publication sending authorization changed.");
        await tx.CommitAsync(ct);
    }

    private static JsonElement BuildCreateBody(MeetingPublication row, StoredPlan plan,
        MeetingPublicationStep step, string? parentId, Guid attempt)
    {
        var draft = plan.Reviewed.Draft;
        var fields = new Dictionary<string, object>
        {
            ["project"] = new { id = row.JiraProjectId },
            ["issuetype"] = new { id = step.StepIndex == 0 ? row.ParentIssueTypeId : row.SubtaskIssueTypeId }
        };
        if (step.StepIndex == 0)
        {
            fields["summary"] = draft.Title;
            fields["labels"] = new[] { "from-meeting", draft.Label, step.CorrelationMarker };
            var paragraphs = new List<object>();
            if (!string.IsNullOrEmpty(draft.Description))
                foreach (var line in draft.Description.Split('\n'))
                    paragraphs.Add(Paragraph(line));
            if (draft.Acceptance.Length > 0)
            {
                paragraphs.Add(new { type = "heading", attrs = new { level = 3 },
                    content = new[] { new { type = "text", text = "Acceptance criteria" } } });
                paragraphs.Add(new { type = "bulletList", content = draft.Acceptance.Select(a =>
                    new { type = "listItem", content = new[] { Paragraph(a) } }).ToArray() });
            }
            if (paragraphs.Count == 0) paragraphs.Add(Paragraph("From an approved meeting."));
            fields["description"] = new { type = "doc", version = 1, content = paragraphs };
        }
        else
        {
            var child = draft.Subtasks[step.StepIndex - 1];
            var assignment = plan.Assignees.SingleOrDefault(a => a.Ordinal == child.Ordinal);
            if (!NumericId(parentId) || (child.Assignee is not null && assignment is null))
                throw new RequestFailureException(409, "Subtask parent or assignee needs review.");
            if (assignment is not null)
                fields["assignee"] = new { accountId = assignment.AccountId };
            fields["summary"] = child.Title;
            fields["parent"] = new { id = parentId };
            fields["labels"] = new[] { "from-meeting", step.CorrelationMarker };
            if (child.Tag is not null)
            {
                if (!plan.SubtaskFields.Any(f => f.Key == "description" && f.CanSet))
                    throw new RequestFailureException(409, "Subtask tag cannot be retained in Jira.");
                fields["description"] = new { type = "doc", version = 1,
                    content = new[] { Paragraph("Tag: " + child.Tag) } };
            }
        }
        return JsonSerializer.SerializeToElement(new
        {
            fields,
            properties = new[] { new { key = JiraApiClient.MeetingCreationPropertyKey,
                value = new { version = 1, marker = step.CorrelationMarker,
                    stepFingerprint = step.StepFingerprint, attemptId = attempt.ToString("D") } } }
        }, Json);
    }

    private static object Paragraph(string text)
    {
        var content = text.Length == 0 ? Array.Empty<object>() :
            new object[] { new { type = "text", text } };
        return new { type = "paragraph", content };
    }

    private async Task RecordOutcomeAsync(MeetingPublication row, MeetingPublicationStep step,
        Guid attempt, JiraApiClient.MutationOutcome result, CancellationToken ct)
    {
        // Recording a historical remote effect must not depend on a permission
        // that may have been revoked after the network request was sent.
        await using var tx = await db.Database.BeginTransactionAsync(IsolationLevel.Serializable, ct);
        var now = DateTime.UtcNow;
        var attemptRows = db.Set<MeetingPublicationStep>().Where(s =>
            s.PublicationId == row.Id && s.StepIndex == step.StepIndex &&
            s.AttemptId == attempt && s.StepFingerprint == step.StepFingerprint &&
            db.Set<MeetingPublication>().Any(p => p.Id == row.Id &&
                p.CompanyId == row.CompanyId && p.EmployeeId == row.EmployeeId &&
                p.PayloadFingerprint == row.PayloadFingerprint));
        var recorded = await attemptRows.AsNoTracking().SingleOrDefaultAsync(ct)
            ?? throw new RequestFailureException(409, "Publication outcome requires reconciliation.");
        // Only positive evidence can resolve an unknown attempt. A delayed
        // rejection or notSent outcome must never make an unknown write retryable.
        if (recorded.State == "succeeded")
        {
            if (result.State == "unknown" || (result.State == "succeeded" &&
                recorded.ResultIssueId == result.IssueId && recorded.ResultIssueKey == result.IssueKey))
            {
                await tx.CommitAsync(ct);
                return;
            }
            throw new RequestFailureException(409, "Publication outcome conflicts with recorded success.");
        }
        if (recorded.State == "unknown" && result.State == "unknown")
        {
            await tx.CommitAsync(ct);
            return;
        }
        if (recorded.State != "sending" && !(recorded.State == "unknown" && result.State == "succeeded"))
            throw new RequestFailureException(409, "Publication outcome requires reconciliation.");
        var changed = await attemptRows.Where(s => s.State == recorded.State)
            .ExecuteUpdateAsync(set => set.SetProperty(s => s.State, result.State)
                .SetProperty(s => s.HttpStatus, result.HttpStatus)
                .SetProperty(s => s.ResultIssueId, result.IssueId)
                .SetProperty(s => s.ResultIssueKey, result.IssueKey)
                .SetProperty(s => s.CompletedAtUtc, (DateTime?)now), ct);
        if (changed != 1)
            throw new RequestFailureException(409, "Publication outcome requires reconciliation.");
        AuthorizationAudit.StageDelta(db, row.CompanyId, row.EmployeeId, "MeetingPublication.RecordOutcome",
            "MeetingPublication", row.Id.ToString("D"), [recorded.State],
            [result.State, "step:" + step.StepIndex, "attempt:" + attempt.ToString("D"),
                "revision:" + row.ApprovedRevision]);
        await db.SaveChangesAsync(ct);
        await tx.CommitAsync(ct);
    }

    // Internal claim primitive; the gate prevents premature consumption of
    // attempts before reservation-aware dispatch is available.
    internal async Task<Guid> ClaimStepAsync(string meetingId, string draftId, int index,
        MeetingPublicationRequest input, CancellationToken ct)
    {
        if (!PublicationDispatchReady())
            throw new RequestFailureException(503, "Meeting publication dispatch is disabled.");
        ValidateRequest(meetingId, draftId, input);
        var reservation = await ValidateContinuationAsync(meetingId, draftId, index, input, "pending", null, ct);
        await using var tx = await db.Database.BeginTransactionAsync(IsolationLevel.Serializable, ct);
        var row = await FindPublicationAsync(tenant.CompanyId, meetingId, draftId, ct)
            ?? throw new RequestFailureException(404, "Meeting publication not found.");
        await RecheckLedgerScopeAsync(row, ct);
        MatchRequest(row, input);
        var steps = await ReadStepsAsync(row.Id, ct);
        VerifyStoredPlan(row, steps);
        MatchContinuation(reservation, row, steps, index);
        if (index < 0 || index >= steps.Length || steps[index].StepIndex != index ||
            steps[index].State != "pending" || steps[index].AttemptId is not null ||
            steps.Take(index).Any(s => s.State != "succeeded") ||
            steps.Skip(index + 1).Any(s => s.State != "pending" || s.AttemptId.HasValue) ||
            (index > 0 && (steps[0].State != "succeeded" || !NumericId(steps[0].ResultIssueId))))
            throw new RequestFailureException(409, "Publication step is not eligible for a new attempt.");
        var attempt = Guid.NewGuid();
        var target = steps[index];
        var now = DateTime.UtcNow;
        var changed = await db.Set<MeetingPublicationStep>().Where(s => s.PublicationId == row.Id &&
            s.StepIndex == index && s.State == "pending" && s.AttemptId == null &&
            s.StepFingerprint == target.StepFingerprint)
            .ExecuteUpdateAsync(set => set.SetProperty(s => s.State, "claimed")
                .SetProperty(s => s.AttemptId, (Guid?)attempt)
                .SetProperty(s => s.AttemptStartedAtUtc, (DateTime?)now), ct);
        if (changed != 1) throw new RequestFailureException(409, "Publication step already claimed.");
        AuthorizationAudit.StageDelta(db, row.CompanyId, row.EmployeeId, "MeetingPublication.Claim",
            "MeetingPublication", row.Id.ToString("D"), ["pending"], ["claimed", "step:" + index,
                "attempt:" + attempt.ToString("D")]);
        await db.SaveChangesAsync(ct);
        await tx.CommitAsync(ct);
        return attempt;
    }

    private async Task<ReviewedDraft> ReadReviewedDraftAsync(string meetingId, string draftId, int revision,
        CancellationToken ct)
    {
        var company = tenant.CompanyId;
        var employee = actor.EmployeeId;
        await RequirePublishPermissionAsync(company, employee, ct);
        var meeting = await meetings.GetAsync(meetingId, ct);
        try
        {
            using var json = JsonDocument.Parse(meeting.Body);
            var root = json.RootElement;
            if (Text(root, "sourceId") != meetingId || Text(root, "projectKey") is not { } project)
                throw new RequestFailureException(404, "Meeting not found.");
            if (Text(root, "status") != "approved")
                throw new RequestFailureException(409, "Approve the meeting before publishing its drafts.");
            var draft = FindDraft(root, draftId, revision);
            var access = await projectAccess.GetScopeAsync(company, employee, ct);
            if (!access.MeetingProjectIds.Contains(project, StringComparer.OrdinalIgnoreCase))
                throw new RequestFailureException(403, "Meeting project is not accessible.");
            var key = access.JiraKeys.FirstOrDefault(k => string.Equals(k, project, StringComparison.OrdinalIgnoreCase));
            if (key is null)
                key = await db.Projects.IgnoreQueryFilters().AsNoTracking()
                    .Where(p => p.CompanyId == company && p.ProjectId == project &&
                        p.JiraProject != null && p.JiraProject.CompanyId == company)
                    .Select(p => p.JiraProject!.Key).SingleOrDefaultAsync(ct);
            if (key is null || !access.JiraKeys.Contains(key, StringComparer.OrdinalIgnoreCase))
                throw new RequestFailureException(409, "This meeting has no accessible mapped Jira project.");
            var mapped = await db.JiraProjects.IgnoreQueryFilters().AsNoTracking()
                .Where(p => p.CompanyId == company && p.Key == key)
                .Select(p => new { p.ExternalId, p.Key }).SingleOrDefaultAsync(ct);
            var connection = await db.JiraConnections.AsNoTracking()
                .Where(c => c.CompanyId == company && c.status && c.JiraConnectionType == JiraConnectionType.Company)
                .Select(c => new { c.Id, c.CloudId, c.JiraAccountId, c.LastSyncedAt,
                    HasCredentials = c.EncryptedAccessToken != "" }).SingleOrDefaultAsync(ct);
            if (mapped is null || !NumericId(mapped.ExternalId) || mapped.Key != key ||
                connection is null || connection.LastSyncedAt is null || !connection.HasCredentials ||
                string.IsNullOrWhiteSpace(connection.CloudId) || string.IsNullOrWhiteSpace(connection.JiraAccountId))
                throw new RequestFailureException(409, "Connect and synchronize the company Jira site first.");
            await RequirePublishPermissionAsync(company, employee, ct);
            return new(new(company, employee, project, mapped.ExternalId, key,
                connection.Id, connection.CloudId, connection.JiraAccountId), draft);
        }
        catch (JsonException)
        { throw new RequestFailureException(503, "Invalid approved meeting response."); }
    }

    private async Task VerifyProviderAsync(Scope scope, CancellationToken ct)
    {
        try
        {
            // Read the actual company actor and live project rather than trusting
            // a project key or the configured OAuth scope alone.
            using var myself = await jira.SendAsync(scope.ConnectionId, HttpMethod.Get,
                "/rest/api/3/myself", cancellationToken: ct);
            using var project = await jira.SendAsync(scope.ConnectionId, HttpMethod.Get,
                "/rest/api/3/project/" + Uri.EscapeDataString(scope.JiraProjectId), cancellationToken: ct);
            if (myself is null || Text(myself.RootElement, "accountId") != scope.JiraAccountId ||
                project is null || Text(project.RootElement, "id") != scope.JiraProjectId ||
                Text(project.RootElement, "key") != scope.JiraProjectKey)
                throw new RequestFailureException(409, "The company Jira account or mapped project changed.");
            using var permissions = await jira.SendAsync(scope.ConnectionId, HttpMethod.Get,
                "/rest/api/3/mypermissions?projectId=" + Uri.EscapeDataString(scope.JiraProjectId) +
                "&permissions=CREATE_ISSUES%2CBROWSE_PROJECTS", cancellationToken: ct);
            if (permissions is null || !permissions.RootElement.TryGetProperty("permissions", out var grants) ||
                grants.ValueKind != JsonValueKind.Object ||
                new[] { "CREATE_ISSUES", "BROWSE_PROJECTS" }.Any(k => !grants.TryGetProperty(k, out var g) ||
                    g.ValueKind != JsonValueKind.Object || !g.TryGetProperty("havePermission", out var v) ||
                    v.ValueKind != JsonValueKind.True))
                throw new RequestFailureException(403, "The company Jira account cannot create issues in this project.");
        }
        catch (HttpRequestException ex) when (ex.StatusCode is HttpStatusCode.Forbidden or HttpStatusCode.NotFound)
        { throw new RequestFailureException(403, "The company Jira account cannot access this project."); }
        catch (HttpRequestException ex) when (ex.StatusCode == HttpStatusCode.Unauthorized)
        { throw new RequestFailureException(409, "Reconnect the company Jira account."); }
        catch (HttpRequestException)
        { throw new RequestFailureException(503, "Jira publication validation is unavailable."); }
        catch (CryptographicException)
        { throw new RequestFailureException(409, "Reconnect the company Jira account."); }
        catch (InvalidOperationException)
        { throw new RequestFailureException(409, "The company Jira connection changed."); }
        catch (JsonException)
        { throw new RequestFailureException(503, "Invalid Jira publication validation response."); }
    }

    private static Draft FindDraft(JsonElement meeting, string draftId, int revision)
    {
        Draft? result = null;
        if (!meeting.TryGetProperty("items", out var items) || items.ValueKind != JsonValueKind.Array)
            throw new RequestFailureException(503, "Invalid meeting items.");
        foreach (var item in items.EnumerateArray())
        {
            if (item.ValueKind != JsonValueKind.Object || !item.TryGetProperty("drafts", out var drafts) ||
                drafts.ValueKind != JsonValueKind.Array)
                throw new RequestFailureException(503, "Invalid meeting drafts.");
            foreach (var draft in drafts.EnumerateArray())
            {
                if (Text(draft, "id") != draftId) continue;
                if (result is not null) throw new RequestFailureException(503, "Ambiguous draft identity.");
                if (Text(item, "status") != "approved" ||
                    !item.TryGetProperty("needsReview", out var needsReview) || needsReview.ValueKind != JsonValueKind.False ||
                    Text(draft, "status") != "approved" ||
                    !draft.TryGetProperty("stale", out var stale) || stale.ValueKind != JsonValueKind.False ||
                    Text(draft, "jiraKey") is not null)
                    throw new RequestFailureException(409, "Only a current, approved, unpublished draft is eligible.");
                var actual = 0;
                if (draft.TryGetProperty("revision", out var rev) &&
                    (rev.ValueKind != JsonValueKind.Number || !rev.TryGetInt32(out actual) || actual < 0))
                    throw new RequestFailureException(503, "Invalid draft revision.");
                if (actual != revision) throw new RequestFailureException(409, "The draft changed. Reload the meeting.");
                var title = Text(draft, "title");
                var label = Text(draft, "jiraLabel");
                var itemId = Text(item, "id");
                var description = OptionalText(draft, "description");
                if (!ValidShort(title) || !ValidIdentifier(itemId) || label is not { Length: > 0 and <= 255 } ||
                    label.Any(c => char.IsWhiteSpace(c) || char.IsControl(c)) || description?.Length > 4000)
                    throw new RequestFailureException(409, "Approved draft contains invalid publication fields.");
                if (!draft.TryGetProperty("acceptance", out var acceptance) || acceptance.ValueKind != JsonValueKind.Array ||
                    acceptance.GetArrayLength() > 50 || !draft.TryGetProperty("subtasks", out var subtasks) ||
                    subtasks.ValueKind != JsonValueKind.Array || subtasks.GetArrayLength() > 50)
                    throw new RequestFailureException(409, "Approved draft exceeds publication limits.");
                var criteria = acceptance.EnumerateArray().Select(a => a.ValueKind == JsonValueKind.String
                    ? a.GetString() : null).ToArray();
                if (criteria.Any(a => !ValidShort(a)))
                    throw new RequestFailureException(409, "Approved acceptance criteria are invalid.");
                var children = subtasks.EnumerateArray().Select((s, index) =>
                {
                    var childTitle = Text(s, "title");
                    var tag = OptionalText(s, "tag");
                    var assignee = OptionalText(s, "assignee");
                    if (!ValidShort(childTitle) || (tag is not null && !ValidShort(tag)) ||
                        (assignee is not null && !ValidShort(assignee)))
                        throw new RequestFailureException(409, "Approved subtask contains invalid publication fields.");
                    return new MeetingPublicationSubtask(index, childTitle!, tag, assignee);
                }).ToArray();
                result = new(itemId!, title!, description, criteria.Select(a => a!).ToArray(), children, label, actual);
            }
        }
        return result ?? throw new RequestFailureException(404, "Draft not found in this meeting.");
    }

    private static void ValidateRequest(string meetingId, string draftId, MeetingPublicationRequest input)
    {
        if (!ValidIdentifier(meetingId) || !ValidIdentifier(draftId) ||
            input.ExpectedRevision is not int revision || revision < 0 ||
            input.RequestId is not Guid requestId || requestId == Guid.Empty ||
            (input.ParentIssueTypeId is not null && !NumericId(input.ParentIssueTypeId)) ||
            (input.SubtaskIssueTypeId is not null && !NumericId(input.SubtaskIssueTypeId)) ||
            (input.AssigneeChoices is { } choices && (choices.Count > 50 ||
                choices.Any(c => c is null || c.Ordinal is < 0 or > 49 ||
                    (c.AccountId is not null && !ValidAccount(c.AccountId)) ||
                    (c.Search is not null && (c.Search.Length > 255 || c.Search.Any(char.IsControl))) ||
                    c.StartAt is < 0 or > 950 || c.StartAt % 50 != 0 ||
                    (c.AccountId is not null && (c.Search is not null || c.StartAt != 0))) ||
                choices.Select(c => c.Ordinal).Distinct().Count() != choices.Count)) ||
            (input.PayloadFingerprint is not null && (input.PayloadFingerprint.Length != 64 ||
                !input.PayloadFingerprint.All(c => char.IsAsciiDigit(c) || c is >= 'A' and <= 'F'))))
            throw new RequestFailureException(400, "Invalid meeting publication request.");
    }

    private static bool ValidIdentifier(string? value) => value is { Length: > 0 and <= 200 } &&
        value is not ("." or "..") && Regex.IsMatch(value, @"\A[A-Za-z0-9_.:-]+\z", RegexOptions.CultureInvariant);
    private static bool NumericId(string? value) => value is { Length: > 0 and <= 64 } && value.All(char.IsAsciiDigit);
    private static bool ValidShort(string? value) => !string.IsNullOrWhiteSpace(value) && value.Length <= 255;
    private static string? Text(JsonElement element, string key) => element.ValueKind == JsonValueKind.Object &&
        element.TryGetProperty(key, out var value) && value.ValueKind == JsonValueKind.String &&
        !string.IsNullOrWhiteSpace(value.GetString()) ? value.GetString() : null;
    private static string? OptionalText(JsonElement element, string key)
    {
        if (element.ValueKind != JsonValueKind.Object)
            throw new RequestFailureException(409, "Invalid approved draft data.");
        if (!element.TryGetProperty(key, out var value) || value.ValueKind == JsonValueKind.Null) return null;
        if (value.ValueKind != JsonValueKind.String)
            throw new RequestFailureException(409, "Invalid approved draft text.");
        return value.GetString();
    }
    private static string Digest<T>(T value) =>
        Convert.ToHexString(SHA256.HashData(JsonSerializer.SerializeToUtf8Bytes(value, Json)));
}
