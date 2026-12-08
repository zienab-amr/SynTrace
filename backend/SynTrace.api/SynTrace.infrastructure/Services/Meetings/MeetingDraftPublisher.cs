using System.Net;
using System.Security.Cryptography;
using System.Text.Json;
using System.Text.RegularExpressions;
using Microsoft.EntityFrameworkCore;
using SynTrace.Application.Contracts;
using SynTrace.Application.Contracts.Meetings;
using SynTrace.Application.Exceptions;
using SynTrace.Domain.Enums;
using SynTrace.Infrastructure.Integrations.Jira;
using SynTrace.Infrastructure.Persistence.Context;
using SynTrace.Infrastructure.Services.Assistant;

namespace SynTrace.Infrastructure.Services.Meetings;

// Meeting publication retains the existing distinct meeting permission and
// company Jira connection policy. Preparation is read-only. MD-03/04 must
// replace the old in-memory publication mechanism before any Jira mutation.
public sealed class MeetingDraftPublisher(
    IMeetingGateway meetings, IMeetingPermissionService permissionService, ICurrentTenant tenant,
    ICurrentEmployee actor, AssistantProjectAccess projectAccess, SynTraceDbContext db,
    JiraApiClient jira, JiraPreviewMetadataService metadata) : IMeetingDraftPublisher
{
    private static readonly JsonSerializerOptions Json = new(JsonSerializerDefaults.Web);
    private sealed record Draft(string ItemId, string Title, string? Description, string[] Acceptance,
        MeetingPublicationSubtask[] Subtasks, string Label, int Revision);
    private sealed record Scope(string CompanyId, string EmployeeId, string MeetingProject,
        string JiraProjectId, string JiraProjectKey, string ConnectionId, string CloudId, string JiraAccountId);
    private sealed record ReviewedDraft(Scope Scope, Draft Draft);

    public async Task<MeetingPublicationPreparation> PrepareAsync(string meetingId, string draftId,
        MeetingPublicationRequest input, CancellationToken ct)
    {
        ValidateRequest(meetingId, draftId, input);
        var initial = await ReadReviewedDraftAsync(meetingId, draftId, input.ExpectedRevision!.Value, ct);
        var scope = initial.Scope;
        using var deadline = CancellationTokenSource.CreateLinkedTokenSource(ct);
        deadline.CancelAfter(TimeSpan.FromMinutes(3));
        await VerifyProviderAsync(scope, deadline.Token);
        var resolved = await metadata.ResolveMeetingCreateAsync(scope.ConnectionId, scope.JiraProjectId,
            input.ParentIssueTypeId, input.SubtaskIssueTypeId, initial.Draft.Subtasks.Length != 0, deadline.Token);
        var blockers = resolved.Blockers.Select(b => new MeetingPublicationBlocker(b.Code, b.Field, b.Detail)).ToList();
        // Draft assignees are display text, not Jira account IDs. Do not silently
        // drop or guess these assignments. Tags are retained in the reviewed content.
        foreach (var child in initial.Draft.Subtasks.Where(s => s.Assignee is not null))
            blockers.Add(new("subtaskAssigneeResolutionRequired", "subtasks", "ordinal:" + child.Ordinal));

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
        var fingerprint = blockers.Count == 0 ? Digest(new
        {
            version = 1, meetingId, draftId, reviewed = initial,
            resolved.ParentId, resolved.SubtaskId, resolved.ParentFields, resolved.SubtaskFields
        }) : null;
        if (input.PayloadFingerprint is not null && input.PayloadFingerprint != fingerprint)
            throw new RequestFailureException(409, "The publication payload changed. Prepare it again.");

        var draft = initial.Draft;
        return new(1, meetingId, draftId, draft.Revision, input.RequestId!.Value, scope.JiraProjectKey,
            draft.Title, draft.Description, draft.Acceptance, draft.Subtasks,
            resolved.ParentId, resolved.SubtaskId,
            resolved.ParentChoices.Select(t => new MeetingPublicationIssueType(t.Id, t.Name)).ToArray(),
            resolved.SubtaskChoices.Select(t => new MeetingPublicationIssueType(t.Id, t.Name)).ToArray(),
            blockers, fingerprint, blockers.Count == 0, false, false);
    }

    public async Task<PublishedDraft> PublishAsync(string meetingId, string draftId,
        MeetingPublicationRequest input, CancellationToken ct)
    {
        ValidateRequest(meetingId, draftId, input);
        await RequirePublishPermissionAsync(tenant.CompanyId, actor.EmployeeId, ct);
        if (input.PayloadFingerprint is null)
            throw new RequestFailureException(400, "Prepare and review the publication payload first.");
        // No legacy bypass: even a valid prepared payload cannot trigger a Jira
        // create before MD-03/04 and end-to-end validation. No retrying transport.
        throw new RequestFailureException(503, "Meeting draft publication is disabled pending durable execution validation.");
    }

    private async Task RequirePublishPermissionAsync(string company, string employee, CancellationToken ct)
    {
        var grants = await permissionService.GetForEmployeeAsync(company, employee, ct);
        if (!MeetingOperationPolicy.CanPublishJiraTasks(grants))
            throw new RequestFailureException(403, "Meeting publication permission is required.");
        if (!await db.Companies.AsNoTracking().AnyAsync(c => c.CompanyId == company &&
                c.SuspendedAtUtc == null, ct))
            throw new RequestFailureException(403, "Organization integration is unavailable.");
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
