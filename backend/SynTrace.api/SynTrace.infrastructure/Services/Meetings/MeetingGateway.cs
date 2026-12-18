using System.Net.Http.Json;
using System.Text.Json.Nodes;
using Microsoft.EntityFrameworkCore;
using SynTrace.Domain.Entities;
using SynTrace.Infrastructure.Persistence.Context;
using System.Text.Json;
using System.Text.RegularExpressions;
using Microsoft.Extensions.Options;
using SynTrace.Application.Contracts;
using SynTrace.Application.Contracts.Meetings;
using SynTrace.Application.Exceptions;
using SynTrace.Infrastructure.Options;
using SynTrace.Infrastructure.Services.Assistant;

namespace SynTrace.Infrastructure.Services.Meetings;

/// <summary>Tenant and permission boundary for the internal AI meeting API. AI owns the document and extraction state.</summary>
public sealed class MeetingGateway(
    ICurrentTenant tenant, ICurrentEmployee actor, IMeetingPermissionService permissionService,
    AssistantProjectAccess projectAccess, IHttpClientFactory clients, IOptions<AiServiceOptions> options,
    SynTraceDbContext db)
    : IMeetingGateway
{
    private sealed record Context(string CompanyId, string EmployeeId, string[] Projects,
        string[] JiraKeys, IReadOnlySet<string> Grants);
    private sealed record Source(MeetingGatewayResult Result, string Status, string ProjectKey);
    private const int MaxText = 400_000;
    // The AI's own limits, so the user gets a clear message instead of a generic rejection.
    private const int MaxDocument = 40_000;
    private const int MaxInstruction = 500;
    private const int MaxPart = 8_000;
    private const int MaxRequirement = 400;
    private const int MaxLiveQuestion = 400;

    public async Task<MeetingGatewayResult> CreateAsync(CreateMeetingRequest input, CancellationToken ct)
    {
        var ctx = await GetContextAsync(ct);
        RequireOperation(MeetingOperationPolicy.CanCreate(ctx.Grants));
        var project = ctx.Projects.FirstOrDefault(p => string.Equals(p, input.ProjectKey, StringComparison.OrdinalIgnoreCase))
            ?? throw new RequestFailureException(403, "Project is not accessible.");
        if (input.SourceType is not ("online" or "offline" or "note" or "pdf") ||
            input.Title?.Length > 300 || input.MeetingDate?.Length > 40 ||
            input.Text?.Length > MaxText)
            throw new RequestFailureException(400, "Invalid meeting source or field length.");
        MeetingSourceInput.Validate(input);
        if (input.Glossary is { } glossary && glossary.GetRawText().Length > 20_000)
            throw new RequestFailureException(400, "Glossary is too long.");
        string? linked = null;
        if (!string.IsNullOrWhiteSpace(input.LinkedSourceId))
        {
            // A correction belongs to an approved meeting of the same project.
            Path(input.LinkedSourceId);
            var original = await ReadSourceAsync(ctx, input.LinkedSourceId, ct);
            if (original.Status != "approved")
                throw new RequestFailureException(409, "A correction can only be added to an approved meeting.");
            if (!string.Equals(original.ProjectKey, project, StringComparison.OrdinalIgnoreCase))
                throw new RequestFailureException(400, "A correction must be in the same project as its meeting.");
            linked = input.LinkedSourceId;
        }

        var sourceId = Guid.NewGuid().ToString("D");
        // Commit before the HTTP call. A lost acknowledgement leaves a durable check.
        var originalKey = Guid.Parse(sourceId);
        var pending = DateTime.UtcNow.AddMinutes(10);
        if (input.SourceType == "pdf")
        {
            db.Add(new MeetingOriginalPdf
            {
                SourceId = originalKey, CompanyId = ctx.CompanyId, ProjectKey = project, CheckAfterUtc = pending,
                Content = Convert.FromBase64String(input.PdfBase64!)
            });
            await db.SaveChangesAsync(ct);
        }
        Task<MeetingGatewayResult> Submit() => SendAsync(HttpMethod.Post, "/meetings", new
        {
            companyId = ctx.CompanyId, allowedProjects = ctx.Projects,
            sourceId, projectKey = project,
            sourceType = input.SourceType, title = input.Title, meetingDate = input.MeetingDate,
            text = input.Text, pdfBase64 = input.PdfBase64, pdfKind = input.PdfKind, createdBy = ctx.EmployeeId,
            glossary = input.Glossary ?? JsonSerializer.SerializeToElement(Array.Empty<string>()), linkedSourceId = linked
        }, ct, expectedSourceId: sourceId, expectedProject: project);
        if (input.SourceType != "pdf") return await Submit();
        var staged = db.Set<MeetingOriginalPdf>().Where(p => p.SourceId == originalKey &&
            p.CompanyId == ctx.CompanyId && p.ProjectKey == project && p.CheckAfterUtc == pending);
        MeetingGatewayResult accepted;
        try { accepted = await Submit(); }
        catch (RequestFailureException ex) when (ex.StatusCode is 400 or 413 or 422)
        {
            await staged.ExecuteDeleteAsync(CancellationToken.None);
            throw;
        }
        await staged.ExecuteUpdateAsync(s => s.SetProperty(p => p.CheckAfterUtc, (DateTime?)null),
            CancellationToken.None);
        return accepted;
    }

    public async Task<MeetingGatewayResult> RetryAsync(string id, CancellationToken ct)
    {
        var ctx = await GetContextAsync(ct);
        Require(ctx, MeetingPermission.Edit);
        Require(ctx, MeetingPermission.ReadPending);
        var source = await ReadSourceAsync(ctx, id, ct);
        if (source.Status != "failed")
            throw new RequestFailureException(409, "Only a meeting whose analysis failed can be retried.");
        return await SendAsync(HttpMethod.Post, Path(id) + "/retry", new
        {
            companyId = ctx.CompanyId, allowedProjects = ctx.Projects
        }, ct, expectedProject: source.ProjectKey);
    }

    // Trusted internal caller only. This new AI endpoint is a required
    // dependency; missing/invalid acknowledgement must never authorize a send.
    public async Task EnsurePublicationReservationAsync(string id, string draftId,
        MeetingPublicationReservationRequest input, CancellationToken ct)
    {
        var path = Path(id) + "/drafts/" + SafeId(draftId, "draft") + "/publication-reservation";
        var ctx = await GetContextAsync(ct);
        RequireOperation(MeetingOperationPolicy.CanPublishJiraTasks(ctx.Grants));
        if (!ctx.Projects.Contains(input.ProjectKey, StringComparer.Ordinal) ||
            !ctx.JiraKeys.Contains(input.JiraProjectKey, StringComparer.Ordinal))
            throw new RequestFailureException(403, "Meeting publication project is not accessible.");
        if (input.PublicationId == Guid.Empty || input.ApprovedRevision < 0 ||
            input.PayloadFingerprint is not { Length: 64 } ||
            (input.ParentIssueId is null) != (input.ParentIssueKey is null))
            throw new RequestFailureException(409, "Invalid publication reservation identity.");
        var result = await SendAsync(HttpMethod.Put, path, new
        {
            contractVersion = 1, companyId = ctx.CompanyId, reviewerId = ctx.EmployeeId,
            allowedProjects = new[] { input.ProjectKey },
            input.ProjectKey, input.ItemId, input.PublicationId, input.ApprovedRevision,
            input.PayloadFingerprint, input.JiraProjectId, input.JiraProjectKey, input.CloudId,
            expectedDraft = new { input.Title, input.Description, input.Acceptance, input.Subtasks, input.JiraLabel },
            input.ParentIssueId, input.ParentIssueKey
        }, ct);
        try
        {
            using var doc = JsonDocument.Parse(result.Body);
            var root = doc.RootElement;
            static bool ExactNullable(JsonElement obj, string key, string? expected) =>
                obj.TryGetProperty(key, out var value) && (expected is null
                    ? value.ValueKind == JsonValueKind.Null
                    : value.ValueKind == JsonValueKind.String && value.GetString() == expected);
            if (result.StatusCode != 200 || root.ValueKind != JsonValueKind.Object ||
                !root.TryGetProperty("contractVersion", out var version) ||
                version.ValueKind != JsonValueKind.Number || !version.TryGetInt32(out var v) || v != 1 ||
                DraftText(root, "state") != "reserved" || DraftText(root, "companyId") != ctx.CompanyId ||
                DraftText(root, "reviewerId") != ctx.EmployeeId ||
                DraftText(root, "sourceId") != id || DraftText(root, "draftId") != draftId ||
                DraftText(root, "itemId") != input.ItemId || DraftText(root, "projectKey") != input.ProjectKey ||
                !Guid.TryParse(DraftText(root, "publicationId"), out var publicationId) ||
                publicationId != input.PublicationId ||
                !root.TryGetProperty("approvedRevision", out var revision) ||
                revision.ValueKind != JsonValueKind.Number || !revision.TryGetInt32(out var r) ||
                r != input.ApprovedRevision || DraftText(root, "payloadFingerprint") != input.PayloadFingerprint ||
                DraftText(root, "jiraProjectId") != input.JiraProjectId ||
                DraftText(root, "jiraProjectKey") != input.JiraProjectKey || DraftText(root, "cloudId") != input.CloudId ||
                !ExactNullable(root, "parentIssueId", input.ParentIssueId) ||
                !ExactNullable(root, "parentIssueKey", input.ParentIssueKey))
                throw new RequestFailureException(503, "AI publication reservation acknowledgement did not match.");
        }
        catch (JsonException)
        { throw new RequestFailureException(503, "Invalid AI publication reservation acknowledgement."); }
    }

    public async Task CompletePublicationAsync(string id, string draftId,
        MeetingPublicationCompletionRequest input, CancellationToken ct)
    {
        var ctx = await GetContextAsync(ct);
        RequireOperation(MeetingOperationPolicy.CanPublishJiraTasks(ctx.Grants));
        if (!ctx.Projects.Contains(input.ProjectKey, StringComparer.Ordinal) ||
            !ctx.JiraKeys.Contains(input.JiraProjectKey, StringComparer.Ordinal))
            throw new RequestFailureException(403, "Meeting publication project is not accessible.");
        if (input.PublicationId == Guid.Empty || input.ApprovedRevision < 0 ||
            input.PayloadFingerprint is not { Length: 64 } ||
            input.Issues.Count is < 1 or > 51 ||
            input.Issues.Where((issue, index) => issue.StepIndex != index).Any())
            throw new RequestFailureException(409, "Invalid publication completion identity.");
        var path = Path(id) + "/drafts/" + SafeId(draftId, "draft") + "/publication-completion";
        var result = await SendAsync(HttpMethod.Put, path, new
        {
            contractVersion = 1, companyId = ctx.CompanyId, reviewerId = ctx.EmployeeId,
            allowedProjects = new[] { input.ProjectKey },
            input.ProjectKey, input.ItemId, input.PublicationId, input.ApprovedRevision,
            input.PayloadFingerprint, input.JiraProjectId, input.JiraProjectKey, input.CloudId,
            issues = input.Issues
        }, ct);
        try
        {
            using var doc = JsonDocument.Parse(result.Body);
            var root = doc.RootElement;
            if (result.StatusCode != 200 || root.ValueKind != JsonValueKind.Object ||
                !root.TryGetProperty("contractVersion", out var version) ||
                version.ValueKind != JsonValueKind.Number || !version.TryGetInt32(out var v) || v != 1 ||
                DraftText(root, "state") != "completed" || DraftText(root, "companyId") != ctx.CompanyId ||
                DraftText(root, "reviewerId") != ctx.EmployeeId ||
                DraftText(root, "sourceId") != id || DraftText(root, "draftId") != draftId ||
                DraftText(root, "itemId") != input.ItemId || DraftText(root, "projectKey") != input.ProjectKey ||
                !Guid.TryParse(DraftText(root, "publicationId"), out var publicationId) ||
                publicationId != input.PublicationId ||
                !root.TryGetProperty("approvedRevision", out var revision) ||
                revision.ValueKind != JsonValueKind.Number || !revision.TryGetInt32(out var r) ||
                r != input.ApprovedRevision || DraftText(root, "payloadFingerprint") != input.PayloadFingerprint ||
                DraftText(root, "jiraProjectId") != input.JiraProjectId ||
                DraftText(root, "jiraProjectKey") != input.JiraProjectKey || DraftText(root, "cloudId") != input.CloudId ||
                !root.TryGetProperty("issues", out var issues) || issues.ValueKind != JsonValueKind.Array ||
                issues.GetArrayLength() != input.Issues.Count)
                throw new RequestFailureException(503, "AI publication completion acknowledgement did not match.");
            var index = 0;
            foreach (var issue in issues.EnumerateArray())
            {
                var expected = input.Issues[index++];
                if (issue.ValueKind != JsonValueKind.Object ||
                    !issue.TryGetProperty("stepIndex", out var ordinal) ||
                    ordinal.ValueKind != JsonValueKind.Number || !ordinal.TryGetInt32(out var i) ||
                    i != expected.StepIndex || DraftText(issue, "issueId") != expected.IssueId ||
                    DraftText(issue, "issueKey") != expected.IssueKey)
                    throw new RequestFailureException(503, "AI publication issue results did not match.");
            }
        }
        catch (JsonException)
        { throw new RequestFailureException(503, "Invalid AI publication completion acknowledgement."); }
    }

    public async Task<MeetingGatewayResult> DeleteAsync(string id, CancellationToken ct)
    {
        var ctx = await GetContextAsync(ct);
        Require(ctx, MeetingPermission.Delete);
        var source = await ReadSourceAsync(ctx, id, ct);
        if (source.Status == "approved")
            Require(ctx, MeetingPermission.Approve);
        if (!Guid.TryParseExact(id, "D", out var key))
            return await SendAsync(HttpMethod.Delete, Path(id) + Query(ctx), null, ct);
        var rows = Originals(ctx, source, key);
        var due = DateTime.UtcNow.AddMinutes(10);
        var marked = await rows.ExecuteUpdateAsync(s => s
            .SetProperty(p => p.CheckAfterUtc, due).SetProperty(p => p.MissingOnce, false), ct);
        var deleted = await SendAsync(HttpMethod.Delete, Path(id) + Query(ctx), null, ct);
        if (marked != 0)
            await rows.ExecuteDeleteAsync(CancellationToken.None);
        return deleted;
    }

    public async Task<MeetingGatewayResult> ListAsync(string projectKey, string? status, CancellationToken ct)
    {
        var ctx = await GetContextAsync(ct);
        RequireReadPermission(ctx);
        var project = RequireProject(ctx, projectKey);
        if (status is not (null or "processing" or "pending_review" or "approved" or "failed"))
            throw new RequestFailureException(400, "Invalid meeting status.");
        if (status is not null)
            RequireRead(ctx, status);
        if (!ctx.Grants.Contains(MeetingPermission.ReadPending))
            status = "approved";

        var path = ProjectPath(project, "/meetings") + Query(ctx) +
            (status is null ? "" : "&status=" + Uri.EscapeDataString(status));
        var result = await SendAsync(HttpMethod.Get, path, null, ct);
        // The AI list supports only one status filter. For a pending-only reader,
        // filter the internal list before returning it, never forwarding approved metadata.
        return FilterMeetingList(ctx, project, status, result);
    }

    public async Task<MeetingGatewayResult> GetRequirementsAsync(string projectKey, string? query, CancellationToken ct)
    {
        var ctx = await GetContextAsync(ct);
        Require(ctx, MeetingPermission.ReadApproved);
        var project = RequireProject(ctx, projectKey);
        if (query?.Length > 300) throw new RequestFailureException(400, "The search text is too long.");
        var path = ProjectPath(project, "/requirements") + Query(ctx) +
            (string.IsNullOrWhiteSpace(query) ? "" : "&q=" + Uri.EscapeDataString(query.Trim()));
        return await SendAsync(HttpMethod.Get, path, null, ct);
    }

    public async Task<MeetingGatewayResult> EditRequirementAsync(string requirementId, EditRequirementRequest input,
        CancellationToken ct)
    {
        var ctx = await GetContextAsync(ct);
        Require(ctx, MeetingPermission.ReadApproved);
        Require(ctx, MeetingPermission.Edit);
        var text = input.Text?.Trim();
        if (string.IsNullOrEmpty(text) || text.Length > MaxRequirement)
            throw new RequestFailureException(400, $"A requirement must contain 1-{MaxRequirement} characters.");
        return await SendAsync(HttpMethod.Patch, "/requirements/" + SafeId(requirementId, "requirement"), new
        {
            companyId = ctx.CompanyId, allowedProjects = ctx.Projects, text, editedBy = ctx.EmployeeId
        }, ct);
    }

    public async Task<MeetingGatewayResult> GetOpenQuestionsAsync(string projectKey, CancellationToken ct)
    {
        var ctx = await GetContextAsync(ct);
        Require(ctx, MeetingPermission.ReadApproved);
        var project = RequireProject(ctx, projectKey);
        return await SendAsync(HttpMethod.Get, ProjectPath(project, "/open-questions") + Query(ctx), null, ct);
    }

    public async Task<MeetingGatewayResult> StartLiveSessionAsync(StartLiveSessionRequest input, CancellationToken ct)
    {
        var ctx = await GetContextAsync(ct);
        RequireOperation(MeetingOperationPolicy.CanUseLiveAgent(ctx.Grants));
        var project = RequireProject(ctx, input.ProjectKey);
        if (input.Title?.Length > 300) throw new RequestFailureException(400, "The title is too long.");
        // The session id is the backend's, so a client cannot reopen another team's session by guessing.
        var id = Guid.NewGuid().ToString("D");
        return await SendAsync(HttpMethod.Put, LivePath(id), new
        {
            companyId = ctx.CompanyId, allowedProjects = ctx.Projects, projectKey = project,
            title = input.Title, startedBy = ctx.EmployeeId
        }, ct, expectedProject: project);
    }

    public async Task<MeetingGatewayResult> GetLiveSessionAsync(string sessionId, CancellationToken ct)
    {
        var ctx = await GetContextAsync(ct);
        RequireOperation(MeetingOperationPolicy.CanUseLiveAgent(ctx.Grants));
        return await SendAsync(HttpMethod.Get, LivePath(sessionId) + Query(ctx), null, ct);
    }

    public async Task<MeetingGatewayResult> AssistLiveSessionAsync(string sessionId, LiveAssistRequest input,
        CancellationToken ct)
    {
        var ctx = await GetContextAsync(ct);
        RequireOperation(MeetingOperationPolicy.CanUseLiveAgent(ctx.Grants));
        var dismiss = input.Dismiss ?? [];
        if (input.Transcript?.Length > MaxText || input.Question?.Length > MaxLiveQuestion ||
            dismiss.Count > 100 || dismiss.Any(InvalidItemId))
            throw new RequestFailureException(400, "Invalid live meeting request.");
        return await SendAsync(HttpMethod.Post, LivePath(sessionId) + "/assist", new
        {
            companyId = ctx.CompanyId, allowedProjects = ctx.Projects,
            transcript = input.Transcript ?? "", question = input.Question, dismiss
        }, ct);
    }

    public async Task<MeetingGatewayResult> WrapUpLiveSessionAsync(string sessionId, LiveWrapUpRequest input,
        CancellationToken ct)
    {
        var ctx = await GetContextAsync(ct);
        RequireOperation(MeetingOperationPolicy.CanUseLiveAgent(ctx.Grants));
        if (string.IsNullOrWhiteSpace(input.Transcript) || input.Transcript.Length > MaxText)
            throw new RequestFailureException(400, "The transcript is required for the wrap-up.");
        return await SendAsync(HttpMethod.Post, LivePath(sessionId) + "/wrap-up", new
        {
            companyId = ctx.CompanyId, allowedProjects = ctx.Projects, transcript = input.Transcript
        }, ct);
    }

    public async Task<MeetingGatewayResult> EndLiveSessionAsync(string sessionId, LiveEndRequest input,
        CancellationToken ct)
    {
        var ctx = await GetContextAsync(ct);
        RequireOperation(MeetingOperationPolicy.CanUseLiveAgent(ctx.Grants));
        var transcript = string.IsNullOrWhiteSpace(input.Transcript) ? null : input.Transcript;
        if (transcript is not null)
        {
            // The transcript becomes a meeting waiting for review, like an upload.
            RequireOperation(MeetingOperationPolicy.CanCreate(ctx.Grants));
            if (transcript.Length > MaxText) throw new RequestFailureException(400, "The transcript is too long.");
        }
        if (input.MeetingDate?.Length > 40) throw new RequestFailureException(400, "Invalid meeting date.");
        return await SendAsync(HttpMethod.Post, LivePath(sessionId) + "/end", new
        {
            companyId = ctx.CompanyId, allowedProjects = ctx.Projects, transcript,
            meetingDate = input.MeetingDate, createdBy = ctx.EmployeeId
        }, ct);
    }

    public async Task<MeetingGatewayResult> DeleteLiveSessionAsync(string sessionId, CancellationToken ct)
    {
        var ctx = await GetContextAsync(ct);
        Require(ctx, MeetingPermission.ManageLiveSessions);
        return await SendAsync(HttpMethod.Delete, LivePath(sessionId) + Query(ctx), null, ct);
    }

    public async Task<MeetingGatewayResult> GetAsync(string id, CancellationToken ct)
    {
        var ctx = await GetContextAsync(ct);
        RequireReadPermission(ctx);
        var source = await ReadSourceAsync(ctx, id, ct);
        RequireRead(ctx, source.Status);
        var data = JsonNode.Parse(source.Result.Body)!.AsObject();
        if (data["sourceType"]?.GetValue<string>() != "pdf") return source.Result;
        data["hasOriginalPdf"] = ctx.Grants.Contains(MeetingPermission.ExportPdf)
            && Guid.TryParseExact(id, "D", out var key) && await Originals(ctx, source, key).AnyAsync(ct);
        return source.Result with { Body = JsonSerializer.SerializeToUtf8Bytes(data) };
    }

    private IQueryable<MeetingOriginalPdf> Originals(Context ctx, Source source, Guid key) =>
        db.Set<MeetingOriginalPdf>().AsNoTracking().Where(p => p.CompanyId == ctx.CompanyId &&
            p.ProjectKey == source.ProjectKey && p.SourceId == key);

    public async Task<MeetingGatewayResult> OriginalAsync(string id, int? page, CancellationToken ct)
    {
        var ctx = await GetContextAsync(ct);
        RequireReadPermission(ctx);
        Require(ctx, MeetingPermission.ExportPdf);
        if (!Guid.TryParseExact(id, "D", out var key) || page is < 1 or > 100)
            throw new RequestFailureException(404, "PDF not found.");
        var source = await ReadSourceAsync(ctx, id, ct);
        RequireRead(ctx, source.Status);
        using var doc = JsonDocument.Parse(source.Result.Body);
        if (!doc.RootElement.TryGetProperty("sourceType", out var kind) || kind.GetString() != "pdf" ||
            (page.HasValue && (!doc.RootElement.TryGetProperty("pageCount", out var count)
                || !count.TryGetInt32(out var pages) || page.Value > pages)))
            throw new RequestFailureException(404, "PDF page not found.");
        var bytes = await Originals(ctx, source, key).Select(p => p.Content).SingleOrDefaultAsync(ct)
            ?? throw new RequestFailureException(404, "Original PDF unavailable.");
        if (page is null) return new(200, bytes, "application/pdf", $"meeting-{key:D}.pdf");
        return await SendAsync(HttpMethod.Post, $"/internal/meeting-pdf/pages/{page}", bytes, ct);
    }

    public async Task<MeetingGatewayResult> GetDocumentAsync(string id, CancellationToken ct)
    {
        var ctx = await GetContextAsync(ct);
        RequireReadPermission(ctx);
        var source = await ReadSourceAsync(ctx, id, ct);
        RequireRead(ctx, source.Status);
        var document = await SendAsync(HttpMethod.Get, Path(id) + "/document" + Query(ctx), null, ct);
        try
        {
            using var json = JsonDocument.Parse(document.Body);
            if (json.RootElement.ValueKind != JsonValueKind.Object ||
                !json.RootElement.TryGetProperty("status", out var state) || state.ValueKind != JsonValueKind.String ||
                state.GetString() is not ("processing" or "pending_review" or "approved" or "failed"))
                throw new RequestFailureException(503, "Invalid meeting document state.");
            RequireRead(ctx, state.GetString()!);
        }
        catch (JsonException)
        {
            throw new RequestFailureException(503, "Invalid meeting document response.");
        }
        return document;
    }

    public async Task<MeetingGatewayResult> EditDocumentAsync(string id, EditMeetingDocumentRequest input, CancellationToken ct)
    {
        var ctx = await GetContextAsync(ct);
        Require(ctx, MeetingPermission.Edit);
        Require(ctx, MeetingPermission.ReadPending);
        if (string.IsNullOrWhiteSpace(input.Text) || input.Text.Length > MaxDocument)
            throw new RequestFailureException(400, $"The meeting document must contain 1-{MaxDocument} characters.");
        var source = await RequirePendingAsync(ctx, id, ct);
        return await SendAsync(HttpMethod.Put, Path(id) + "/document", new
        {
            companyId = ctx.CompanyId, allowedProjects = ctx.Projects, text = input.Text, editedBy = ctx.EmployeeId
        }, ct, expectedProject: source.ProjectKey);
    }

    public async Task<MeetingGatewayResult> RewriteDocumentAsync(string id, RewriteMeetingDocumentRequest input, CancellationToken ct)
    {
        var ctx = await GetContextAsync(ct);
        Require(ctx, MeetingPermission.Edit);
        Require(ctx, MeetingPermission.ReadPending);
        Require(ctx, MeetingPermission.UseAgent);
        string? part = null;
        if (input.Part is { } selected && selected.ValueKind != JsonValueKind.Null)
        {
            if (selected.ValueKind != JsonValueKind.String)
                throw new RequestFailureException(400, "The selected part must be text.");
            part = selected.GetString();
        }
        if (string.IsNullOrWhiteSpace(input.Instruction) || input.Instruction.Length > MaxInstruction ||
            part?.Length > MaxPart)
            throw new RequestFailureException(400,
                $"The instruction must contain 1-{MaxInstruction} characters and the selected part at most {MaxPart}.");
        await RequirePendingAsync(ctx, id, ct);
        return await SendAsync(HttpMethod.Post, Path(id) + "/document/rewrite", new
        {
            companyId = ctx.CompanyId, allowedProjects = ctx.Projects,
            instruction = input.Instruction, part = string.IsNullOrWhiteSpace(part) ? null : part
        }, ct);
    }

    public async Task<MeetingGatewayResult> ReviewAsync(string id, ReviewMeetingRequest input, CancellationToken ct)
    {
        var ctx = await GetContextAsync(ct);
        RequireOperation(MeetingOperationPolicy.CanReview(ctx.Grants));
        var approve = input.Approve ?? [];
        var delete = input.Delete ?? [];
        var links = input.Links ?? new Dictionary<string, string[]>();
        if (approve.Count > 500 || delete.Count > 500 || links.Count > 500 ||
            approve.Concat(delete).Any(InvalidItemId) || approve.Intersect(delete, StringComparer.Ordinal).Any() ||
            links.Any(pair => InvalidItemId(pair.Key) || pair.Value is null || pair.Value.Length > 500 ||
                pair.Value.Any(key => !IsAllowedJiraKey(ctx, key))))
            throw new RequestFailureException(400, "Invalid review items or Jira links.");
        var source = await RequirePendingAsync(ctx, id, ct);
        return await SendAsync(HttpMethod.Post, Path(id) + "/review", new
        {
            companyId = ctx.CompanyId, allowedProjects = ctx.Projects,
            reviewerId = ctx.EmployeeId, approve, delete, links
        }, ct, expectedProject: source.ProjectKey);
    }

    public async Task<MeetingGatewayResult> ReviewDraftAsync(string id, string draftId,
        ReviewMeetingDraftRequest input, CancellationToken ct)
    {
        var path = Path(id) + "/drafts/" + SafeId(draftId, "draft") + "/review";
        var ctx = await GetContextAsync(ct);
        var hasEdits = input.Title is not null || input.Description is not null ||
            input.Acceptance is not null || input.Subtasks is not null;
        if (input.ExpectedRevision is not int revision || revision < 0 || revision == int.MaxValue ||
            input.Action is not ("save" or "approve") || (input.Action == "save" && !hasEdits) ||
            (input.Title is not null && !ValidDraftShort(input.Title)) || input.Description?.Length > 4000 ||
            input.Acceptance?.Count > 50 || input.Acceptance?.Any(t => !ValidDraftShort(t)) == true ||
            input.Subtasks?.Count > 50 || input.Subtasks?.Any(t => t is null || !ValidDraftShort(t.Title) ||
                (t.Tag is not null && !ValidDraftShort(t.Tag)) ||
                (t.Assignee is not null && !ValidDraftShort(t.Assignee))) == true)
            throw new RequestFailureException(400, "Invalid draft review action, revision or editable fields.");

        var approving = input.Action == "approve";
        RequireOperation(MeetingOperationPolicy.CanReviewDraft(ctx.Grants, approving, hasEdits));
        var source = await ReadSourceAsync(ctx, id, ct);
        if (source.Status != "approved")
            throw new RequestFailureException(409, "Approve the meeting before reviewing its draft.");
        ValidateDraftReviewState(source.Result, draftId, revision, "pending");

        // Re-read grants and project scope before forwarding; AI also checks
        // approved source/item, pending draft and expected revision in its transaction.
        var current = await GetContextAsync(ct);
        RequireOperation(MeetingOperationPolicy.CanReviewDraft(current.Grants, approving, hasEdits));
        if (current.CompanyId != ctx.CompanyId || current.EmployeeId != ctx.EmployeeId ||
            !current.Projects.Contains(source.ProjectKey, StringComparer.OrdinalIgnoreCase))
            throw new RequestFailureException(403, "Meeting access changed.");

        // Explicitly include only allowed fields. Null means omitted; empty
        // lists and empty description intentionally clear those values.
        var payload = new Dictionary<string, object>
        {
            ["companyId"] = current.CompanyId, ["reviewerId"] = current.EmployeeId,
            ["allowedProjects"] = new[] { source.ProjectKey },
            ["expectedRevision"] = revision, ["action"] = input.Action
        };
        if (input.Title is not null) payload["title"] = input.Title.Trim();
        if (input.Description is not null) payload["description"] = input.Description;
        if (input.Acceptance is not null) payload["acceptance"] = input.Acceptance.Select(t => t.Trim()).ToArray();
        if (input.Subtasks is not null)
            payload["subtasks"] = input.Subtasks.Select(t =>
            {
                var task = new Dictionary<string, string> { ["title"] = t.Title.Trim() };
                if (t.Tag is not null) task["tag"] = t.Tag.Trim();
                if (t.Assignee is not null) task["assignee"] = t.Assignee.Trim();
                return task;
            }).ToArray();

        var result = await SendAsync(HttpMethod.Post, path, payload, ct);
        // The returned meeting includes related items. Validate identity and
        // current read scope before releasing the result to the caller.
        try
        {
            using var doc = JsonDocument.Parse(result.Body);
            var root = doc.RootElement;
            if (DraftText(root, "sourceId") != id || DraftText(root, "projectKey") != source.ProjectKey ||
                DraftText(root, "status") != "approved")
                throw new RequestFailureException(503, "Invalid draft review response scope.");
        }
        catch (JsonException)
        { throw new RequestFailureException(503, "Invalid draft review response."); }
        ValidateDraftReviewState(result, draftId, revision + 1, approving ? "approved" : "pending");
        var final = await GetContextAsync(ct);
        Require(final, MeetingPermission.ReadApproved);
        if (final.CompanyId != ctx.CompanyId || final.EmployeeId != ctx.EmployeeId ||
            !final.Projects.Contains(source.ProjectKey, StringComparer.OrdinalIgnoreCase))
            throw new RequestFailureException(403, "Meeting access changed.");
        return result;
    }

    private static bool ValidDraftShort(string? text) =>
        !string.IsNullOrWhiteSpace(text) && text.Trim().Length <= 255;

    private static string? DraftText(JsonElement obj, string key) =>
        obj.ValueKind == JsonValueKind.Object && obj.TryGetProperty(key, out var v) &&
        v.ValueKind == JsonValueKind.String ? v.GetString() : null;

    private static void ValidateDraftReviewState(MeetingGatewayResult source, string draftId,
        int revision, string requiredState)
    {
        try
        {
            using var doc = JsonDocument.Parse(source.Body);
            if (doc.RootElement.ValueKind != JsonValueKind.Object ||
                !doc.RootElement.TryGetProperty("items", out var items) || items.ValueKind != JsonValueKind.Array)
                throw new RequestFailureException(503, "Invalid meeting items.");
            var matches = 0;
            foreach (var item in items.EnumerateArray())
            {
                if (item.ValueKind != JsonValueKind.Object ||
                    !item.TryGetProperty("drafts", out var drafts) || drafts.ValueKind != JsonValueKind.Array)
                    throw new RequestFailureException(503, "Invalid meeting drafts.");
                foreach (var draft in drafts.EnumerateArray())
                {
                    if (DraftText(draft, "id") != draftId) continue;
                    matches++;
                    if (DraftText(item, "status") != "approved" ||
                        !item.TryGetProperty("needsReview", out var needsReview) || needsReview.ValueKind != JsonValueKind.False ||
                        DraftText(draft, "status") != requiredState ||
                        !draft.TryGetProperty("stale", out var stale) || stale.ValueKind != JsonValueKind.False ||
                        !string.IsNullOrWhiteSpace(DraftText(draft, "jiraKey")))
                        throw new RequestFailureException(409, "This draft is not available for review. Reload the meeting.");
                    var actual = 0;
                    if (draft.TryGetProperty("revision", out var rev) &&
                        (rev.ValueKind != JsonValueKind.Number || !rev.TryGetInt32(out actual) || actual < 0))
                        throw new RequestFailureException(503, "Invalid draft revision.");
                    if (actual != revision)
                        throw new RequestFailureException(409, "The draft changed. Reload the meeting.");
                }
            }
            if (matches == 0) throw new RequestFailureException(404, "Draft not found in this meeting.");
            if (matches != 1) throw new RequestFailureException(503, "Ambiguous meeting draft identity.");
        }
        catch (JsonException)
        { throw new RequestFailureException(503, "Invalid meeting draft response."); }
    }

    public async Task<MeetingGatewayResult> GetPdfAsync(string id, CancellationToken ct)
    {
        var ctx = await GetContextAsync(ct);
        Require(ctx, MeetingPermission.ReadApproved);
        Require(ctx, MeetingPermission.ExportPdf);
        var source = await ReadSourceAsync(ctx, id, ct);
        if (source.Status != "approved") throw new RequestFailureException(409, "Meeting must be approved first.");
        return await SendAsync(HttpMethod.Get, Path(id) + "/requirements.pdf" + Query(ctx), null, ct,
            fileName: $"requirements-{id}.pdf");
    }

    private async Task<Context> GetContextAsync(CancellationToken ct)
    {
        if (!options.Value.EnableMeetingContract)
            throw new RequestFailureException(503, "The new meeting contract is not enabled.");
        var company = tenant.CompanyId;
        var employee = actor.EmployeeId;
        var grants = await permissionService.GetForEmployeeAsync(company, employee, ct);
        var scope = await projectAccess.GetScopeAsync(company, employee, ct);
        var projects = scope.MeetingProjectIds.ToArray();
        if (projects.Length == 0)
            throw new RequestFailureException(403, "No accessible projects are available.");
        return new Context(company, employee, projects, scope.JiraKeys.ToArray(), grants);
    }

    private static void Require(Context ctx, string permission) =>
        RequireOperation(ctx.Grants.Contains(permission));

    private static void RequireOperation(bool allowed)
    {
        if (!allowed)
            throw new RequestFailureException(403, "Meeting permission is required.");
    }

    private static MeetingGatewayResult FilterMeetingList(
        Context ctx, string project, string? requestedStatus, MeetingGatewayResult result)
    {
        try
        {
            using var document = JsonDocument.Parse(result.Body);
            var root = document.RootElement;
            if (root.ValueKind != JsonValueKind.Object ||
                !root.TryGetProperty("meetings", out var meetings) || meetings.ValueKind != JsonValueKind.Array ||
                !root.TryGetProperty("correlationId", out var correlation) ||
                correlation.ValueKind != JsonValueKind.String)
                throw new RequestFailureException(503, "Invalid meeting list response.");

            var visible = new List<JsonElement>();
            foreach (var meeting in meetings.EnumerateArray())
            {
                if (meeting.ValueKind != JsonValueKind.Object ||
                    !meeting.TryGetProperty("status", out var status) || status.ValueKind != JsonValueKind.String ||
                    status.GetString() is not ("processing" or "pending_review" or "approved" or "failed") ||
                    !meeting.TryGetProperty("projectKey", out var key) || key.ValueKind != JsonValueKind.String ||
                    !string.Equals(key.GetString(), project, StringComparison.OrdinalIgnoreCase))
                    throw new RequestFailureException(503, "Invalid meeting list scope or status.");

                var state = status.GetString()!;
                var grant = state == "approved" ? MeetingPermission.ReadApproved : MeetingPermission.ReadPending;
                if (ctx.Grants.Contains(grant) && (requestedStatus is null || requestedStatus == state))
                    visible.Add(meeting);
            }

            return result with { Body = JsonSerializer.SerializeToUtf8Bytes(new
            {
                meetings = visible,
                correlationId = correlation.GetString()
            }) };
        }
        catch (JsonException)
        {
            throw new RequestFailureException(503, "Invalid meeting list response.");
        }
    }

    private static void RequireReadPermission(Context ctx)
    {
        if (!ctx.Grants.Contains(MeetingPermission.ReadApproved) &&
            !ctx.Grants.Contains(MeetingPermission.ReadPending))
            throw new RequestFailureException(403, "Meeting read permission is required.");
    }

    private static void RequireRead(Context ctx, string status) =>
        Require(ctx, status == "approved" ? MeetingPermission.ReadApproved : MeetingPermission.ReadPending);

    private async Task<Source> RequirePendingAsync(Context ctx, string id, CancellationToken ct)
    {
        var source = await ReadSourceAsync(ctx, id, ct);
        if (source.Status != "pending_review")
            throw new RequestFailureException(409, "Meeting must be pending review.");
        // The AI service must enforce this condition atomically too; the preliminary GET is not a lock.
        return source;
    }

    private async Task<Source> ReadSourceAsync(Context ctx, string id, CancellationToken ct)
    {
        var result = await SendAsync(HttpMethod.Get, Path(id) + Query(ctx), null, ct);
        try
        {
            using var doc = JsonDocument.Parse(result.Body);
            var root = doc.RootElement;
            if (root.ValueKind != JsonValueKind.Object ||
                !root.TryGetProperty("sourceId", out var sourceId) || sourceId.ValueKind != JsonValueKind.String ||
                !string.Equals(sourceId.GetString(), id, StringComparison.Ordinal) ||
                !root.TryGetProperty("projectKey", out var project) || project.ValueKind != JsonValueKind.String ||
                !ctx.Projects.Contains(project.GetString(), StringComparer.OrdinalIgnoreCase))
                throw new RequestFailureException(404, "Meeting not found in accessible projects.");
            if (!root.TryGetProperty("status", out var status) || status.ValueKind != JsonValueKind.String ||
                status.GetString() is not ("processing" or "pending_review" or "approved" or "failed"))
                throw new RequestFailureException(503, "Invalid meeting state from AI service.");
            RequireRead(ctx, status.GetString()!);
            return new Source(result, status.GetString()!, project.GetString()!);
        }
        catch (JsonException)
        {
            throw new RequestFailureException(503, "Invalid meeting response from AI service.");
        }
    }

    private static bool InvalidItemId(string? value) => string.IsNullOrWhiteSpace(value) || value.Length > 200;
    private static bool IsAllowedJiraKey(Context ctx, string? key)
    {
        if (string.IsNullOrWhiteSpace(key) || key.Length > 100) return false;
        int separator = key.LastIndexOf('-');
        return separator > 0 && separator < key.Length - 1 &&
            ctx.JiraKeys.Contains(key[..separator], StringComparer.OrdinalIgnoreCase) &&
            key[(separator + 1)..].All(char.IsAsciiDigit);
    }

    private static string Path(string id)
    {
        if (string.IsNullOrWhiteSpace(id) || id.Length > 200 || id is "." or ".." ||
            !Regex.IsMatch(id, @"\A[A-Za-z0-9_.:-]+\z", RegexOptions.CultureInvariant))
            throw new RequestFailureException(400, "Invalid meeting id.");
        return "/meetings/" + Uri.EscapeDataString(id);
    }

    private static string RequireProject(Context ctx, string? projectKey) =>
        ctx.Projects.FirstOrDefault(p => string.Equals(p, projectKey?.Trim(), StringComparison.OrdinalIgnoreCase))
        ?? throw new RequestFailureException(403, "Project is not accessible.");

    private static string ProjectPath(string project, string suffix) =>
        "/projects/" + Uri.EscapeDataString(project) + suffix;

    private static string LivePath(string sessionId)
    {
        // Managed room sessions have a private host-only access path. Legacy
        // manual meeting APIs must not bypass it, even within the same project.
        if (sessionId?.StartsWith("room-", StringComparison.OrdinalIgnoreCase) == true)
            throw new RequestFailureException(404, "Meeting session was not found.");
        return "/live-sessions/" + SafeId(sessionId, "live session");
    }

    private static string SafeId(string? id, string what)
    {
        if (string.IsNullOrWhiteSpace(id) || id.Length > 200 || id is "." or ".." ||
            !Regex.IsMatch(id, @"\A[A-Za-z0-9_.:-]+\z", RegexOptions.CultureInvariant))
            throw new RequestFailureException(400, $"Invalid {what} id.");
        return Uri.EscapeDataString(id);
    }

    private static string Query(Context ctx) =>
        "?companyId=" + Uri.EscapeDataString(ctx.CompanyId) +
        "&allowedProjects=" + Uri.EscapeDataString(string.Join(",", ctx.Projects));

    private async Task<MeetingGatewayResult> SendAsync(HttpMethod method, string path, object? payload,
        CancellationToken ct, string? fileName = null, string? expectedSourceId = null, string? expectedProject = null)
    {
        var config = options.Value;
        if (string.IsNullOrWhiteSpace(config.BaseUrl) || string.IsNullOrWhiteSpace(config.ApiKey))
            throw new RequestFailureException(503, "AI service is not configured.");
        using var request = new HttpRequestMessage(method, config.BaseUrl.TrimEnd('/') + path);
        request.Headers.Add("X-Internal-Api-Key", config.ApiKey);
        var correlation = Guid.NewGuid().ToString("N");
        request.Headers.Add("X-Correlation-Id", correlation);
        var preview = payload is byte[];
        if (payload is byte[] pdf)
        {
            request.Content = new ByteArrayContent(pdf);
            request.Content.Headers.ContentType = new("application/pdf");
        }
        else if (payload is not null) request.Content = JsonContent.Create(payload);
        using var timeout = CancellationTokenSource.CreateLinkedTokenSource(ct);
        timeout.CancelAfter(TimeSpan.FromSeconds(Math.Clamp(config.TimeoutSeconds, 1, 180)));
        try
        {
            using var client = clients.CreateClient(AssistantClient.HttpClientName);
            client.Timeout = Timeout.InfiniteTimeSpan;
            client.MaxResponseContentBufferSize = 24 * 1024 * 1024;
            using var response = await client.SendAsync(request, timeout.Token);
            var code = (int)response.StatusCode;
            if (!response.IsSuccessStatusCode)
                throw new RequestFailureException(code switch
                {
                    400 or 403 or 404 or 409 or 413 or 422 or 429 => code,
                    _ => 503
                }, code switch
                {
                    403 => "Meeting access denied.", 404 => "Meeting not found.",
                    409 => "Meeting state does not allow this operation.",
                    400 or 413 or 422 => "Meeting request rejected by AI service.",
                    429 => "AI service rate limit reached.", _ => "AI meeting service is unavailable."
                });
            if (code == 204)
            {
                if (method != HttpMethod.Delete) throw MeetingResultValidator.Invalid();
                return new(code, [], "application/json");
            }
            var media = response.Content.Headers.ContentType?.MediaType;
            var expected = preview ? "image/png" : fileName is null ? "application/json" : "application/pdf";
            if (!string.Equals(media, expected, StringComparison.OrdinalIgnoreCase))
                throw new RequestFailureException(503, "Unexpected AI response type.");
            var data = await response.Content.ReadAsByteArrayAsync(timeout.Token);
            if (preview)
            {
                if (code != 200 || !data.AsSpan().StartsWith(new byte[] {137,80,78,71,13,10,26,10}))
                    throw MeetingResultValidator.Invalid();
            }
            else if (fileName is null)
                MeetingResultValidator.Gateway(method, path, data, correlation, tenant.CompanyId, expectedSourceId, expectedProject);
            else if (data.Length < 5 || !data.AsSpan(0, 5).SequenceEqual("%PDF-"u8))
                throw MeetingResultValidator.Invalid();
            return new(code, data, expected, fileName);
        }
        catch (OperationCanceledException) when (!ct.IsCancellationRequested)
        {
            throw new RequestFailureException(503, "AI meeting service timed out; check the state before retrying.");
        }
        catch (HttpRequestException)
        {
            throw new RequestFailureException(503, "AI meeting service is unavailable.");
        }
    }
}
