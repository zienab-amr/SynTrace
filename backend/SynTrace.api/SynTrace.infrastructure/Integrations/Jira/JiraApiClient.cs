using System.Net;
using System.Net.Http.Headers;
using System.Net.Http.Json;
using System.Text.Json;
using Microsoft.AspNetCore.DataProtection;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.Options;
using Microsoft.Extensions.Hosting;
using SynTrace.Application.DTOs.Responses;
using SynTrace.Application.Exceptions;
using SynTrace.Domain.Entities;
using SynTrace.Domain.Entities.Jira;
using SynTrace.Domain.Interfaces;
using SynTrace.Infrastructure.Options;
using SynTrace.Infrastructure.Persistence.Context;
using SynTrace.Infrastructure.Services.Meetings;

namespace SynTrace.Infrastructure.Integrations.Jira;

/// <summary>
/// Calls Jira Cloud (https://api.atlassian.com/ex/jira/{cloudId}/...) on behalf of a stored connection.
/// Handles: token decryption, automatic refresh on 401 (rotating refresh tokens are persisted),
/// and 429 back-off. Tokens never appear in exceptions or logs.
/// </summary>
public sealed class JiraApiClient
{
    private const string ApiBase = "https://api.atlassian.com";
    private const int MaxAttempts = 4;

    private readonly SynTraceDbContext _db;
    private readonly IHttpClientFactory _httpClientFactory;
    private readonly IOptions<JiraOAuthOptions> _options;
    private readonly IJiraOAuthConnectionRepository _repository;
    private readonly IDataProtector _protector;
    private readonly IOptions<AiServiceOptions> _aiServiceOptions;
    private readonly IOptions<MeetingPublicationOptions> _meetingPublicationOptions;
    private readonly IOptions<JiraWriteDispatchOptions> _jiraWriteDispatchOptions;
    private readonly IHostEnvironment _environment;

    public JiraApiClient(
        SynTraceDbContext db,
        IHttpClientFactory httpClientFactory,
        IOptions<JiraOAuthOptions> options,
        IJiraOAuthConnectionRepository repository,
        IDataProtectionProvider dataProtectionProvider,
        IOptions<AiServiceOptions> aiServiceOptions,
        IOptions<MeetingPublicationOptions> meetingPublicationOptions,
        IOptions<JiraWriteDispatchOptions> jiraWriteDispatchOptions,
        IHostEnvironment environment)
    {
        _db = db;
        _httpClientFactory = httpClientFactory;
        _options = options;
        _repository = repository;
        _aiServiceOptions = aiServiceOptions;
        _meetingPublicationOptions = meetingPublicationOptions;
        _jiraWriteDispatchOptions = jiraWriteDispatchOptions;
        _environment = environment;
        // MUST be the same purpose string used by JiraOAuthService when encrypting.
        _protector = dataProtectionProvider.CreateProtector("SynTrace.Integrations.Jira.Tokens.v1");
    }

    /// <param name="pathAndQuery">Path after the site root, e.g. "/rest/api/3/project/search?startAt=0".</param>
    /// <returns>Parsed JSON, or null for an empty body (204). Caller disposes.</returns>
    public async Task<JsonDocument?> SendAsync(
        string connectionId,
        HttpMethod method,
        string pathAndQuery,
        object? body = null,
        CancellationToken cancellationToken = default)
    {
        var connection = await GetConnectionAsync(connectionId, cancellationToken);
        // A consent-linked personal identity can intentionally have no token.
        // Never borrow company credentials for a personal API request.
        if (string.IsNullOrWhiteSpace(connection.EncryptedAccessToken))
            throw new InvalidOperationException("This Jira connection is identity-only and has no personal API credentials.");
        var accessToken = _protector.Unprotect(connection.EncryptedAccessToken);
        var refreshed = false;

        for (var attempt = 1; ; attempt++)
        {
            if (!await _db.Companies.AnyAsync(c => c.CompanyId == connection.CompanyId && c.SuspendedAtUtc == null, cancellationToken))
                throw new InvalidOperationException("Organization integration is suspended.");
            using var response = await SendOnceAsync(connection.CloudId, method, pathAndQuery, body, accessToken, cancellationToken);

            if (response.StatusCode == HttpStatusCode.Unauthorized && !refreshed)
            {
                refreshed = true;
                accessToken = await RefreshAccessTokenAsync(connection, cancellationToken);
                continue;
            }

            if (response.StatusCode == HttpStatusCode.TooManyRequests && attempt < MaxAttempts)
            {
                var delay = response.Headers.RetryAfter?.Delta ?? TimeSpan.FromSeconds(5 * attempt);
                await Task.Delay(delay > TimeSpan.FromSeconds(60) ? TimeSpan.FromSeconds(60) : delay, cancellationToken);
                continue;
            }

            var text = await response.Content.ReadAsStringAsync(cancellationToken);

            if (!response.IsSuccessStatusCode)
            {
                // Provider error bodies may contain issue contents or sensitive
                // values; keep the status without copying them into exceptions.
                throw new HttpRequestException(
                    $"Jira API {(int)response.StatusCode} on {method}.",
                    null,
                    response.StatusCode);
            }

            return string.IsNullOrWhiteSpace(text) ? null : JsonDocument.Parse(text);
        }
    }

    internal sealed record MutationOutcome(string State, int? HttpStatus = null,
        string? IssueId = null, string? IssueKey = null, string? CommentId = null);

    // General Jira Write dispatch is restricted to allowlisted Jira Cloud/project
    // scopes in Staging. A <Cloud ID>:* entry allows all projects on that one site;
    // per-employee OAuth ownership and project grants are still revalidated. Meeting
    // publication has its own independent gate.
    internal bool DurableMutationDispatchReady(string? cloudId, string? projectKey) =>
        JiraWriteDispatchGate.IsEnabled(_jiraWriteDispatchOptions.Value, _environment, cloudId, projectKey);

    internal async Task<MutationOutcome> DispatchPreparedStepOnceAsync(
        JiraPreviewStore.ExecutionDispatchPermit permit, CancellationToken ct)
    {
        var claim = permit.Claim;
        var plan = claim.Plan;
        if (!DurableMutationDispatchReady(plan.Authority.CloudId, plan.Authority.ProjectKey))
            return new("notSent");
        if (!permit.TryConsume()) return new("unknown");
        var stepIndex = claim.StepIndex;
        var durableParentIssueId = claim.DurableParentIssueId;
        if (stepIndex < 0 || stepIndex >= plan.Steps.Count) return new("notSent");
        var step = plan.Steps[stepIndex];
        var scope = plan.Authority;
        // Defense in depth: only the exact durable sending attempt is accepted.
        var stepFingerprint = Convert.ToHexString(System.Security.Cryptography.SHA256.HashData(
            JsonSerializer.SerializeToUtf8Bytes(step, new JsonSerializerOptions(JsonSerializerDefaults.Web))));
        if (!await _db.Set<JiraExecutionStep>().AsNoTracking().AnyAsync(r =>
            r.PreviewId == plan.PreviewId && r.Revision == plan.ConfirmedRevision &&
            r.StepIndex == stepIndex && r.State == "sending" && r.AttemptId == claim.AttemptId &&
            r.PlanFingerprint == plan.PlanFingerprint && r.StepFingerprint == stepFingerprint, ct))
            return new("notSent");
        // Never run through SendAsync's automatic refresh/rate-limit retries.
        JiraConnection connection;
        try
        {
            connection = await GetConnectionAsync(scope.PersonalConnectionId, ct);
            if (connection.CompanyId != scope.CompanyId || connection.ConnectedByEmployeeId != scope.EmployeeId ||
                connection.CloudId != scope.CloudId || connection.JiraAccountId != scope.JiraAccountId ||
                connection.JiraConnectionType != SynTrace.Domain.Enums.JiraConnectionType.Employee ||
                string.IsNullOrWhiteSpace(connection.EncryptedAccessToken) ||
                !await _db.Companies.AnyAsync(c => c.CompanyId == scope.CompanyId &&
                    c.SuspendedAtUtc == null, ct))
                return new("notSent");
        }
        catch (InvalidOperationException) { return new("notSent"); }

        object? body = step.Body;
        if (step.Operation is "create" or "createSubtask")
        {
            if (step.Body is null) return new("notSent");
            var node = System.Text.Json.Nodes.JsonNode.Parse(step.Body.Value.GetRawText());
            if (node is not System.Text.Json.Nodes.JsonObject obj ||
                obj["fields"] is not System.Text.Json.Nodes.JsonObject fields)
                return new("notSent");
            if (step.Operation == "createSubtask")
            {
                if (!step.ParentStepIndex.HasValue || string.IsNullOrWhiteSpace(durableParentIssueId) ||
                    durableParentIssueId.Length > 64 || !durableParentIssueId.All(char.IsAsciiDigit))
                    return new("notSent");
                // Verify the durable parent still belongs to the reviewed project.
                using var parent = await SendAsync(scope.PersonalConnectionId, HttpMethod.Get,
                    "/rest/api/3/issue/" + durableParentIssueId + "?fields=project", cancellationToken: ct);
                if (parent is null || ReadReconcileText(parent.RootElement, "id") != durableParentIssueId ||
                    !parent.RootElement.TryGetProperty("fields", out var pf) ||
                    !pf.TryGetProperty("project", out var pp) || ReadReconcileText(pp, "id") != scope.JiraProjectId)
                    return new("notSent");
                fields["parent"] = new System.Text.Json.Nodes.JsonObject { ["id"] = durableParentIssueId };
            }
            else if (step.ParentStepIndex.HasValue || durableParentIssueId is not null) return new("notSent");
            // The opaque attempt marker is created atomically with the issue.
            // Search is only a candidate lookup; a matching property is also required.
            var marker = CreationMarker(claim.AttemptId);
            if (fields.ContainsKey("labels") || obj.ContainsKey("properties")) return new("notSent");
            fields["labels"] = new System.Text.Json.Nodes.JsonArray(System.Text.Json.Nodes.JsonValue.Create(marker));
            obj["properties"] = new System.Text.Json.Nodes.JsonArray(new System.Text.Json.Nodes.JsonObject
            {
                ["key"] = CreationPropertyKey,
                ["value"] = new System.Text.Json.Nodes.JsonObject { ["version"] = 1, ["marker"] = marker,
                    ["stepFingerprint"] = stepFingerprint }
            });
            body = obj;
        }
        else if (step.ParentStepIndex.HasValue || durableParentIssueId is not null) return new("notSent");

        // All provider preflight reads are finished. Check current local grants
        // again and reload the connection, since parent GET may refresh its token.
        try
        {
            await permit.RevalidateAsync(ct);
            connection = await GetConnectionAsync(scope.PersonalConnectionId, ct);
            if (connection.CompanyId != scope.CompanyId || connection.ConnectedByEmployeeId != scope.EmployeeId ||
                connection.CloudId != scope.CloudId || connection.JiraAccountId != scope.JiraAccountId ||
                connection.JiraConnectionType != SynTrace.Domain.Enums.JiraConnectionType.Employee ||
                string.IsNullOrWhiteSpace(connection.EncryptedAccessToken))
                return new("notSent");
        }
        catch (Exception ex) when (ex is RequestFailureException or InvalidOperationException or OperationCanceledException)
        { return new("notSent"); }
        string token;
        try { token = _protector.Unprotect(connection.EncryptedAccessToken); }
        catch (System.Security.Cryptography.CryptographicException) { return new("notSent"); }

        using var deadline = CancellationTokenSource.CreateLinkedTokenSource(ct);
        deadline.CancelAfter(TimeSpan.FromSeconds(45));
        using var client = _httpClientFactory.CreateClient("SynTrace.JiraMutation");
        using var request = new HttpRequestMessage(new HttpMethod(step.Method),
            $"{ApiBase}/ex/jira/{Uri.EscapeDataString(connection.CloudId)}{step.Path}");
        request.Headers.Authorization = new AuthenticationHeaderValue("Bearer", token);
        request.Headers.Accept.Add(new MediaTypeWithQualityHeaderValue("application/json"));
        if (body is not null) request.Content = JsonContent.Create(body);
        ct.ThrowIfCancellationRequested();
        try
        {
            using var response = await client.SendAsync(request, HttpCompletionOption.ResponseHeadersRead, deadline.Token);
            int code = (int)response.StatusCode;
            // Do not turn ambiguous outcomes into a retry. Even 5xx responses
            // can follow a committed remote mutation.
            if (!response.IsSuccessStatusCode)
                return new(code is 400 or 401 or 403 or 404 or 409 or 422 or 429
                    ? "rejected" : "unknown", code);
            if (step.Operation is not ("create" or "createSubtask" or "comment"))
                return new(code == 204 ? "succeeded" : "unknown", code, step.TargetIssueId, step.TargetIssueKey);
            if (code != 201 || response.Content.Headers.ContentLength is > 65536) return new("unknown", code);
            await using var stream = await response.Content.ReadAsStreamAsync(deadline.Token);
            using var buffer = new MemoryStream();
            var bytes = new byte[4096];
            int read;
            while ((read = await stream.ReadAsync(bytes.AsMemory(), deadline.Token)) > 0)
            {
                if (buffer.Length + read > 65536) return new("unknown", code);
                buffer.Write(bytes, 0, read);
            }
            using var doc = JsonDocument.Parse(buffer.ToArray());
            static string? Text(JsonElement obj, string key) => obj.ValueKind == JsonValueKind.Object &&
                obj.TryGetProperty(key, out var v) && v.ValueKind == JsonValueKind.String ? v.GetString() : null;
            var id = Text(doc.RootElement, "id");
            if (string.IsNullOrWhiteSpace(id) || id.Length > 64 || !id.All(char.IsAsciiDigit))
                return new("unknown", code);
            if (step.Operation == "comment")
                return new("succeeded", code, step.TargetIssueId, step.TargetIssueKey, id);
            var key = Text(doc.RootElement, "key");
            if (key is null || !key.StartsWith(scope.ProjectKey + "-", StringComparison.Ordinal) ||
                key.Length > 64 || key.Length == scope.ProjectKey.Length + 1 ||
                !key[(scope.ProjectKey.Length + 1)..].All(char.IsAsciiDigit))
                return new("unknown", code);
            return new("succeeded", code, id, key);
        }
        catch (Exception ex) when (ex is HttpRequestException or OperationCanceledException or IOException or JsonException)
        {
            // The caller records unknown in the durable ledger; never resend.
            return new("unknown");
        }
    }

    // Single-attempt company-connection transport. The permit is generated
    // only after the publication's claimed -> sending fence commits.
    internal async Task<MutationOutcome> DispatchMeetingCreationOnceAsync(
        MeetingDraftPublisher.PublicationDispatchPermit permit, CancellationToken ct)
    {
        var row = permit.Publication;
        if (!MeetingPublicationDispatchGate.IsEnabled(_aiServiceOptions.Value, _meetingPublicationOptions.Value,
            _environment, row.JiraProjectKey))
            return new("blockedPendingLedger");
        if (!permit.TryConsume()) return new("unknown");
        var step = permit.Step;
        if (step.PublicationId != row.Id || step.AttemptId is not Guid attempt ||
            step.Operation is not ("create" or "createSubtask") ||
            (step.Operation == "createSubtask") != (permit.ParentId is not null))
            return new("notSent");

        using var deadline = CancellationTokenSource.CreateLinkedTokenSource(ct);
        deadline.CancelAfter(TimeSpan.FromSeconds(45));
        var tokenCt = deadline.Token;
        try
        {
            // Resolve the parent only by the persisted successful result.
            if (permit.ParentId is { } parentId)
            {
                if (parentId.Length is < 1 or > 64 || !parentId.All(char.IsAsciiDigit) ||
                    !await _db.Set<MeetingPublicationStep>().AsNoTracking().AnyAsync(s =>
                        s.PublicationId == row.Id && s.StepIndex == 0 && s.State == "succeeded" &&
                        s.ResultIssueId == parentId, tokenCt))
                    return new("notSent");
                using var parent = await SendAsync(row.ConnectionId, HttpMethod.Get,
                    "/rest/api/3/issue/" + parentId + "?fields=project", cancellationToken: tokenCt);
                if (parent is null || ReadReconcileText(parent.RootElement, "id") != parentId ||
                    !parent.RootElement.TryGetProperty("fields", out var pf) ||
                    !pf.TryGetProperty("project", out var pp) ||
                    ReadReconcileText(pp, "id") != row.JiraProjectId)
                    return new("notSent");
            }

            var connection = await GetConnectionAsync(row.ConnectionId, tokenCt);
            if (connection.CompanyId != row.CompanyId || connection.CloudId != row.CloudId ||
                connection.JiraAccountId != row.JiraAccountId ||
                connection.JiraConnectionType != SynTrace.Domain.Enums.JiraConnectionType.Company ||
                string.IsNullOrWhiteSpace(connection.EncryptedAccessToken) ||
                !await _db.Companies.AnyAsync(c => c.CompanyId == row.CompanyId && c.SuspendedAtUtc == null, tokenCt))
                return new("notSent");
            if (!await _db.Set<MeetingPublication>().AsNoTracking().AnyAsync(p =>
                p.Id == row.Id && p.CompanyId == row.CompanyId && p.EmployeeId == row.EmployeeId &&
                p.PayloadFingerprint == row.PayloadFingerprint && p.ConnectionId == row.ConnectionId &&
                p.CloudId == row.CloudId && p.JiraAccountId == row.JiraAccountId, tokenCt) ||
                !await _db.Set<MeetingPublicationStep>().AsNoTracking().AnyAsync(s =>
                    s.PublicationId == row.Id && s.StepIndex == step.StepIndex && s.State == "sending" &&
                    s.AttemptId == attempt && s.StepFingerprint == step.StepFingerprint &&
                    s.CorrelationMarker == step.CorrelationMarker, tokenCt))
                return new("notSent");

            try { await permit.RevalidateAsync(tokenCt); }
            catch (Exception ex) when (ex is RequestFailureException or InvalidOperationException or OperationCanceledException)
            { return new("notSent"); }
            string token;
            try { token = _protector.Unprotect(connection.EncryptedAccessToken); }
            catch (System.Security.Cryptography.CryptographicException) { return new("notSent"); }

            // No refresh, rate-limit retry or redirects on a mutation.
            using var client = _httpClientFactory.CreateClient("SynTrace.JiraMutation");
            using var request = new HttpRequestMessage(HttpMethod.Post,
                $"{ApiBase}/ex/jira/{Uri.EscapeDataString(connection.CloudId)}/rest/api/3/issue");
            request.Headers.Authorization = new AuthenticationHeaderValue("Bearer", token);
            request.Headers.Accept.Add(new MediaTypeWithQualityHeaderValue("application/json"));
            request.Content = JsonContent.Create(permit.Body);
            tokenCt.ThrowIfCancellationRequested();
            using var response = await client.SendAsync(request, HttpCompletionOption.ResponseHeadersRead, tokenCt);
            int code = (int)response.StatusCode;
            if (!response.IsSuccessStatusCode)
                return new(code is 400 or 401 or 403 or 404 or 409 or 422 or 429 ? "rejected" : "unknown", code);
            if (code != 201 || response.Content.Headers.ContentLength is > 65536)
                return new("unknown", code);
            await using var stream = await response.Content.ReadAsStreamAsync(tokenCt);
            using var buffer = new MemoryStream();
            var bytes = new byte[4096];
            int read;
            while ((read = await stream.ReadAsync(bytes.AsMemory(), tokenCt)) > 0)
            {
                if (buffer.Length + read > 65536) return new("unknown", code);
                buffer.Write(bytes, 0, read);
            }
            using var doc = JsonDocument.Parse(buffer.ToArray());
            var id = ReadReconcileText(doc.RootElement, "id");
            var key = ReadReconcileText(doc.RootElement, "key");
            if (id is not { Length: > 0 and <= 64 } || !id.All(char.IsAsciiDigit) ||
                key is not { Length: > 0 and <= 64 } ||
                !key.StartsWith(row.JiraProjectKey + "-", StringComparison.Ordinal) ||
                key.Length <= row.JiraProjectKey.Length + 1 ||
                !key[(row.JiraProjectKey.Length + 1)..].All(char.IsAsciiDigit))
                return new("unknown", code);
            return new("succeeded", code, id, key);
        }
        catch (Exception ex) when (ex is HttpRequestException or OperationCanceledException or IOException or
            JsonException or InvalidOperationException or System.Security.Cryptography.CryptographicException)
        { return new("unknown"); }
    }

    private const string CreationPropertyKey = "syntrace.execution.attempt.v1";
    internal static string CreationMarker(Guid attemptId) => "syntrace-exec-" + attemptId.ToString("N");

    private static string? ReadReconcileText(JsonElement e, string key) =>
        e.ValueKind == JsonValueKind.Object && e.TryGetProperty(key, out var value) &&
        value.ValueKind == JsonValueKind.String ? value.GetString() : null;

    internal sealed record CreationObservation(string State, string? IssueId = null, string? IssueKey = null);

    // Only read operations are used. No match, an incomplete page, inaccessible
    // fields or conflicting evidence never constitute proof of noncreation.
    internal async Task<CreationObservation> ObserveCreationAsync(JiraWriteAuthority scope,
        JiraMutationStep step, JiraExecutionStep ledger, string? parentIssueId, CancellationToken ct)
    {
        if (step.Operation is not ("create" or "createSubtask") || ledger.AttemptId is not Guid attempt ||
            ledger.AttemptStartedAtUtc is not DateTime started || step.Body is not JsonElement body ||
            !body.TryGetProperty("fields", out var intended) ||
            !intended.TryGetProperty("issuetype", out var intendedType) ||
            ReadReconcileText(intendedType, "id") is not { Length: > 0 } typeId ||
            scope.JiraProjectId.Length is < 1 or > 64 || !scope.JiraProjectId.All(char.IsAsciiDigit) ||
            (step.Operation == "createSubtask") != (parentIssueId is not null))
            return new("manualReviewRequired");

        return await ObserveMarkedCreationAsync(scope.PersonalConnectionId, scope.JiraProjectId,
            scope.ProjectKey, scope.JiraAccountId, typeId, step.Operation == "createSubtask",
            CreationMarker(attempt), CreationPropertyKey, ledger.StepFingerprint, started,
            parentIssueId, null, null, ct);
    }

    internal const string MeetingCreationPropertyKey = "syntrace.meeting.execution.v1";

    // Distinct company-connection policy, never masquerade as a personal grant.
    // This is only a read of an already attempted action.
    internal async Task<CreationObservation> ObserveMeetingCreationAsync(MeetingPublication publication,
        MeetingPublicationStep step, string? parentIssueId, string? draftLabel, CancellationToken ct)
    {
        if (step.PublicationId != publication.Id ||
            step.Operation is not ("create" or "createSubtask") ||
            step.AttemptId is not Guid attempt || step.AttemptStartedAtUtc is not DateTime started ||
            step.CorrelationMarker != "syntrace-meeting-" + publication.Id.ToString("N") + "-" + step.StepIndex ||
            (step.Operation == "createSubtask") != (parentIssueId is not null) ||
            (step.Operation == "create") != (draftLabel is not null))
            return new("manualReviewRequired");
        var typeId = step.Operation == "create" ? publication.ParentIssueTypeId : publication.SubtaskIssueTypeId;
        if (typeId is not { Length: > 0 and <= 64 } || !typeId.All(char.IsAsciiDigit) ||
            publication.JiraProjectId is not { Length: > 0 and <= 64 } ||
            !publication.JiraProjectId.All(char.IsAsciiDigit))
            return new("manualReviewRequired");
        try
        {
            var connection = await GetConnectionAsync(publication.ConnectionId, ct);
            if (connection.CompanyId != publication.CompanyId || connection.CloudId != publication.CloudId ||
                connection.JiraAccountId != publication.JiraAccountId ||
                connection.JiraConnectionType != SynTrace.Domain.Enums.JiraConnectionType.Company)
                return new("lookupUnavailable");
        }
        catch (InvalidOperationException) { return new("lookupUnavailable"); }
        return await ObserveMarkedCreationAsync(publication.ConnectionId, publication.JiraProjectId,
            publication.JiraProjectKey, publication.JiraAccountId, typeId, step.Operation == "createSubtask",
            step.CorrelationMarker, MeetingCreationPropertyKey, step.StepFingerprint, started,
            parentIssueId, attempt.ToString("D"), draftLabel, ct);
    }

    private async Task<CreationObservation> ObserveMarkedCreationAsync(string connectionId, string projectId,
        string projectKey, string accountId, string typeId, bool isSubtask, string marker,
        string propertyKey, string fingerprint, DateTime started, string? parentIssueId,
        string? attemptId, string? requiredLabel, CancellationToken ct)
    {
        var jql = "project = " + projectId + " AND labels = \"" + marker + "\"";
        using var deadline = CancellationTokenSource.CreateLinkedTokenSource(ct);
        deadline.CancelAfter(TimeSpan.FromSeconds(45));
        try
        {
            using var found = await SendAsync(connectionId, HttpMethod.Get,
                "/rest/api/3/search/jql?jql=" + Uri.EscapeDataString(jql) +
                "&fields=project,creator,issuetype,parent,created,labels&maxResults=2",
                cancellationToken: deadline.Token);
            if (found is null || !found.RootElement.TryGetProperty("issues", out var issues) ||
                issues.ValueKind != JsonValueKind.Array) return new("lookupUnavailable");
            if (issues.GetArrayLength() > 1) return new("multipleCandidates");
            if (!found.RootElement.TryGetProperty("isLast", out var last) || last.ValueKind != JsonValueKind.True ||
                ReadReconcileText(found.RootElement, "nextPageToken") is { Length: > 0 })
                return new("lookupIncomplete");
            if (issues.GetArrayLength() == 0) return new("notObserved");
            var hit = issues[0];
            var id = ReadReconcileText(hit, "id");
            if (id is not { Length: > 0 and <= 64 } || !id.All(char.IsAsciiDigit))
                return new("candidateMismatch");

            // Fetch the actual issue separately rather than trusting search's
            // eventually consistent field values.
            using var current = await SendAsync(connectionId, HttpMethod.Get,
                "/rest/api/3/issue/" + id + "?fields=project,creator,issuetype,parent,created,labels",
                cancellationToken: deadline.Token);
            if (current is null) return new("lookupUnavailable");
            var issue = current.RootElement;
            var key = ReadReconcileText(issue, "key");
            if (ReadReconcileText(issue, "id") != id ||
                key is not { Length: > 0 and <= 64 } ||
                !key.StartsWith(projectKey + "-", StringComparison.Ordinal) ||
                key.Length <= projectKey.Length + 1 ||
                !key[(projectKey.Length + 1)..].All(char.IsAsciiDigit) ||
                !issue.TryGetProperty("fields", out var fields) ||
                !fields.TryGetProperty("project", out var project) ||
                ReadReconcileText(project, "id") != projectId ||
                !fields.TryGetProperty("creator", out var creator) ||
                ReadReconcileText(creator, "accountId") != accountId ||
                !fields.TryGetProperty("issuetype", out var type) || ReadReconcileText(type, "id") != typeId ||
                !type.TryGetProperty("subtask", out var subtask) ||
                subtask.ValueKind != (isSubtask ? JsonValueKind.True : JsonValueKind.False) ||
                !DateTimeOffset.TryParse(ReadReconcileText(fields, "created"),
                    System.Globalization.CultureInfo.InvariantCulture, System.Globalization.DateTimeStyles.AssumeUniversal,
                    out var created) ||
                created.UtcDateTime < started.AddMinutes(-2) || created.UtcDateTime > DateTime.UtcNow.AddMinutes(2) ||
                !fields.TryGetProperty("labels", out var labels) || labels.ValueKind != JsonValueKind.Array ||
                !labels.EnumerateArray().Any(v => v.ValueKind == JsonValueKind.String && v.GetString() == marker))
                return new("candidateMismatch");
            if (parentIssueId is not null && (!fields.TryGetProperty("parent", out var parent) ||
                ReadReconcileText(parent, "id") != parentIssueId))
                return new("candidateMismatch");
            if (parentIssueId is null && fields.TryGetProperty("parent", out var unexpectedParent) &&
                unexpectedParent.ValueKind != JsonValueKind.Null)
                return new("candidateMismatch");

            using var property = await SendAsync(connectionId, HttpMethod.Get,
                "/rest/api/3/issue/" + id + "/properties/" + propertyKey, cancellationToken: deadline.Token);
            if (property is null || ReadReconcileText(property.RootElement, "key") != propertyKey ||
                !property.RootElement.TryGetProperty("value", out var value) ||
                value.ValueKind != JsonValueKind.Object ||
                !value.TryGetProperty("version", out var version) || !version.TryGetInt32(out var v) || v != 1 ||
                ReadReconcileText(value, "marker") != marker ||
                ReadReconcileText(value, "stepFingerprint") != fingerprint ||
                (attemptId is not null && ReadReconcileText(value, "attemptId") != attemptId) ||
                (requiredLabel is not null && !labels.EnumerateArray().Any(v =>
                    v.ValueKind == JsonValueKind.String && v.GetString() == requiredLabel)))
                return new("candidateMismatch");
            return new("observed", id, key);
        }
        catch (OperationCanceledException) when (!ct.IsCancellationRequested) { return new("lookupUnavailable"); }
        catch (Exception ex) when (ex is HttpRequestException or JsonException or InvalidOperationException or
            System.Security.Cryptography.CryptographicException or IOException)
        { return new("lookupUnavailable"); }
    }

    // Scope admission uses the provider's current resource grant, not the
    // scopes in appsettings or an assumed capability of an old access token.
    internal async Task<bool> HasPersonalWriteScopeAsync(string connectionId, string companyId,
        string employeeId, string cloudId, string accountId, CancellationToken ct)
    {
        var connection = await GetConnectionAsync(connectionId, ct);
        if (connection.CompanyId != companyId || connection.ConnectedByEmployeeId != employeeId ||
            connection.CloudId != cloudId || connection.JiraAccountId != accountId ||
            connection.JiraConnectionType != SynTrace.Domain.Enums.JiraConnectionType.Employee ||
            string.IsNullOrWhiteSpace(connection.EncryptedAccessToken))
            return false;
        var token = _protector.Unprotect(connection.EncryptedAccessToken);
        var client = _httpClientFactory.CreateClient();
        for (var attempt = 0; attempt < 2; attempt++)
        {
            if (!await _db.Companies.AnyAsync(c => c.CompanyId == companyId && c.SuspendedAtUtc == null, ct))
                return false;
            using var request = new HttpRequestMessage(HttpMethod.Get,
                "https://api.atlassian.com/oauth/token/accessible-resources");
            request.Headers.Authorization = new AuthenticationHeaderValue("Bearer", token);
            using var response = await client.SendAsync(request, ct);
            if (response.StatusCode == HttpStatusCode.Unauthorized && attempt == 0)
            {
                token = await RefreshAccessTokenAsync(connection, ct);
                continue;
            }
            if (!response.IsSuccessStatusCode)
                throw new HttpRequestException("Jira resource authorization could not be checked.", null, response.StatusCode);
            var resources = await response.Content.ReadFromJsonAsync<List<JiraAccessibleResourceResponse>>(cancellationToken: ct);
            return resources?.Any(r => r.Id == cloudId && r.Scopes is not null &&
                r.Scopes.Contains("write:jira-work", StringComparer.Ordinal) &&
                r.Scopes.Contains("read:jira-work", StringComparer.Ordinal)) == true;
        }
        return false;
    }

    private async Task<HttpResponseMessage> SendOnceAsync(
        string cloudId, HttpMethod method, string pathAndQuery, object? body, string accessToken, CancellationToken ct)
    {
        var client = _httpClientFactory.CreateClient();
        var request = new HttpRequestMessage(method, $"{ApiBase}/ex/jira/{Uri.EscapeDataString(cloudId)}{pathAndQuery}");
        request.Headers.Authorization = new AuthenticationHeaderValue("Bearer", accessToken);
        request.Headers.Accept.Add(new MediaTypeWithQualityHeaderValue("application/json"));
        if (body is not null) request.Content = JsonContent.Create(body);
        return await client.SendAsync(request, ct);
    }

    private async Task<JiraConnection> GetConnectionAsync(string connectionId, CancellationToken ct)
    {
        // Read active credentials afresh; a scoped client must not continue
        // using a cached token after personal disconnect or reauthorization.
        return await _db.JiraConnections.AsNoTracking()
            .SingleOrDefaultAsync(c => c.Id == connectionId && c.status, ct)
            ?? throw new InvalidOperationException("Active Jira connection was not found.");
    }

    private async Task<JiraConnection> ReadRefreshConnectionAsync(JiraConnection expected, CancellationToken ct)
    {
        var current = await GetConnectionAsync(expected.Id, ct);
        if (current.CompanyId != expected.CompanyId || current.ConnectedByEmployeeId != expected.ConnectedByEmployeeId ||
            current.JiraConnectionType != expected.JiraConnectionType || current.CloudId != expected.CloudId ||
            current.JiraAccountId != expected.JiraAccountId || string.IsNullOrWhiteSpace(current.EncryptedAccessToken) ||
            !await _db.Companies.AnyAsync(c => c.CompanyId == expected.CompanyId && c.SuspendedAtUtc == null, ct))
            throw new InvalidOperationException("Jira connection or organization changed.");
        return current;
    }

    private string AdoptRefreshedCredentials(JiraConnection original, JiraConnection current)
    {
        var token = _protector.Unprotect(current.EncryptedAccessToken);
        original.EncryptedAccessToken = current.EncryptedAccessToken;
        original.EncryptedRefreshToken = current.EncryptedRefreshToken;
        return token;
    }

    private async Task<string> RefreshAccessTokenAsync(JiraConnection connection, CancellationToken ct)
    {
        // Another request may already have refreshed the rejected token.
        // Re-read the exact active connection before exchanging a rotating token.
        var current = await ReadRefreshConnectionAsync(connection, ct);
        if (current.EncryptedAccessToken != connection.EncryptedAccessToken)
            return AdoptRefreshedCredentials(connection, current);
        if (string.IsNullOrWhiteSpace(current.EncryptedRefreshToken))
        {
            throw new InvalidOperationException(
                "Jira access token expired and no refresh token is stored. " +
                "Add the 'offline_access' scope and reconnect Jira.");
        }

        var refreshToken = _protector.Unprotect(current.EncryptedRefreshToken);
        var opts = _options.Value;

        var client = _httpClientFactory.CreateClient();
        using var response = await client.PostAsJsonAsync(
            opts.TokenUrl,
            new
            {
                grant_type = "refresh_token",
                client_id = opts.ClientId,
                client_secret = opts.ClientSecret,
                refresh_token = refreshToken
            },
            ct);

        if (!response.IsSuccessStatusCode)
        {
            var latest = await ReadRefreshConnectionAsync(current, ct);
            if (latest.EncryptedAccessToken != current.EncryptedAccessToken)
                return AdoptRefreshedCredentials(connection, latest);
            throw new HttpRequestException(
                $"Jira token refresh failed with status {(int)response.StatusCode}. The user must reconnect Jira.",
                null,
                response.StatusCode);
        }

        var token = await response.Content.ReadFromJsonAsync<JiraOAuthTokenResponse>(cancellationToken: ct);
        if (token is null || string.IsNullOrWhiteSpace(token.AccessToken))
            throw new InvalidOperationException("Jira returned an invalid refresh response.");

        var encAccess = _protector.Protect(token.AccessToken);
        // Atlassian rotates refresh tokens: the new one MUST be stored or the next refresh fails.
        var encRefresh = string.IsNullOrWhiteSpace(token.RefreshToken) ? null : _protector.Protect(token.RefreshToken);

        // Save successful rotation independently of the caller aborting. The
        // compare-and-swap still rejects revoked or changed connections.
        using var persistDeadline = new CancellationTokenSource(TimeSpan.FromSeconds(20));
        var stored = await _repository.TryUpdateConnectionTokensAsync(current, encAccess, encRefresh, persistDeadline.Token);
        var saved = await ReadRefreshConnectionAsync(current, persistDeadline.Token);
        if (!stored && saved.EncryptedAccessToken == current.EncryptedAccessToken)
            throw new InvalidOperationException("Jira credential refresh changed. Reconnect Jira.");
        return AdoptRefreshedCredentials(connection, saved);
    }
}
