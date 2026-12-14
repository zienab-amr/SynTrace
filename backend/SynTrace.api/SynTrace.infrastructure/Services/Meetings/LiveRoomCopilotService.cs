using System.Net.Http.Json;
using System.Text;
using System.Text.Json;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.Options;
using SynTrace.Application.Contracts;
using SynTrace.Application.Contracts.Meetings;
using SynTrace.Application.Exceptions;
using SynTrace.Domain.Entities;
using SynTrace.Domain.Enums;
using SynTrace.Infrastructure.Options;
using SynTrace.Infrastructure.Persistence.Context;

namespace SynTrace.Infrastructure.Services.Meetings;

public sealed class LiveRoomCopilotService(SynTraceDbContext db, ICurrentTenant tenant, ICurrentEmployee employee,
    LiveRoomCopilotAccess access, IHttpClientFactory clients, IOptions<AiServiceOptions> options) : IMeetingCopilotService
{
    private static JsonElement EmptySuggestions => JsonSerializer.SerializeToElement(Array.Empty<object>());

    public async Task<MeetingCopilotState> GetAsync(Guid id, CancellationToken ct)
    {
        var room = await RequireAsync(id, ct);
        var suggestions = EmptySuggestions;
        string? scopeId = null;
        if (room.AiSessionId is string session)
        {
            // Do not expose the AI session identifier or the raw provider response.
            try
            {
                using var result = await SendAsync(HttpMethod.Get, SessionPath(session) + Query(room), null, ct);
                ValidateView(result.RootElement, room, session);
                MeetingResultValidator.LiveView(result.RootElement, session, room.ProjectId);
                room = await RequireAsync(id, ct);
                scopeId = (await access.EvidenceAsync(room, ct)).ScopeId;
                if (Match(result.RootElement, "evidenceScopeId", scopeId))
                    suggestions = Suggestions(result.RootElement);
            }
            catch (RequestFailureException ex) when (ex.StatusCode == 404 && room.AiAnalyzedSequence == 0)
            {
                // The SQL claim can precede creation of the remote session.
            }
            room = await RequireAsync(id, ct);
            if (room.AiSessionId != session)
                throw new RequestFailureException(409, "Meeting analysis changed. Reload.");
        }
        return new(id, room.Status.ToString(), room.ProcessingStatus.ToString(), room.AiAnalysisInFlight,
            room.NextTranscriptSequence - 1, room.AiAnalyzedSequence, room.AiAnalysisError, suggestions, room.AiRecoveredOperationId, scopeId);
    }

    public async Task<MeetingRecoveredAnswer> ReadRecoveredAnswerAsync(Guid id, Guid operationId, CancellationToken ct)
    {
        var room = await RequireAsync(id, ct);
        if (operationId == Guid.Empty || room.AiRecoveredOperationId != operationId || room.AiSessionId is not string session)
            throw new RequestFailureException(404, "Recovered answer is unavailable.");
        var key = MeetingOperationProtocol.Key(operationId, "apply")!;
        using var response = await SendAsync(HttpMethod.Get, SessionPath(session) + "/operations/" + key + Query(room), null, ct);
        var root = response.RootElement;
        if (!Match(root, "operationId", key) || !Match(root, "sessionId", session) ||
            !Match(root, "companyId", room.CompanyId) || !Match(root, "projectKey", room.ProjectId) ||
            !Match(root, "action", "assist") || !Match(root, "status", "completed") ||
            !root.TryGetProperty("result", out var result) || result.ValueKind != JsonValueKind.Object)
            throw new RequestFailureException(503, "Recovered answer is unavailable.");
        var current = await RequireAsync(id, ct);
        if (current.AiSessionId != session || current.AiRecoveredOperationId != operationId)
            throw new RequestFailureException(409, "Recovered answer changed. Reload.");
        if (!Match(result, "evidenceScopeId", (await access.EvidenceAsync(current, ct)).ScopeId))
            return new(operationId, null);
        MeetingResultValidator.LiveSuggestions(result, null);
        JsonElement? answer = result.TryGetProperty("answer", out var value) && value.ValueKind != JsonValueKind.Null
            ? value.Clone() : null;
        return new(operationId, answer);
    }

    public Task<MeetingCopilotActionResponse> AskAsync(Guid id, MeetingCopilotQuestion request, CancellationToken ct)
    {
        var question = request.Question?.Trim();
        if (string.IsNullOrWhiteSpace(question) || question.Length > 400)
            throw new RequestFailureException(400, "A question of 1-400 characters is required.");
        return ActAsync(id, "ask", question, null, ct);
    }

    public Task<MeetingCopilotActionResponse> DismissAsync(Guid id, MeetingCopilotDismiss request, CancellationToken ct)
    {
        var suggestionId = request.SuggestionId;
        if (suggestionId is not { Length: > 0 and <= 200 } ||
            !suggestionId.All(c => char.IsAsciiLetterOrDigit(c) || c is '-' or '_' or '.' or ':'))
            throw new RequestFailureException(400, "Invalid suggestion ID.");
        return ActAsync(id, "dismiss", null, suggestionId, ct);
    }

    public Task<MeetingCopilotActionResponse> WrapUpAsync(Guid id, CancellationToken ct) =>
        ActAsync(id, "wrap-up", null, null, ct);

    private async Task<MeetingCopilotActionResponse> ActAsync(Guid id, string action, string? question,
        string? dismiss, CancellationToken ct)
    {
        EnsureConfigured();
        var room = await RequireAsync(id, ct);
        if (room.UseIncrementalAiTranscript && !options.Value.EnableMeetingOperationRecovery)
            throw new RequestFailureException(503, "Incremental meeting operation recovery is unavailable.");
        if (room.Status != MeetingRoomStatus.Active)
            throw new RequestFailureException(409, "Meeting is not active.");
        if (room.AiAnalysisInFlight || room.ProcessingStatus == MeetingProcessingStatus.Failed)
            throw new RequestFailureException(409, "Meeting analysis is busy or requires reconciliation.");
        if (room.NextTranscriptSequence != room.AiAnalyzedSequence + 1)
            throw new RequestFailureException(409, "New transcript is being analyzed. Retry shortly.");
        if (action == "wrap-up" && room.AiAnalyzedSequence == 0)
            throw new RequestFailureException(409, "No transcript is available for wrap-up.");
        if (dismiss is not null && room.AiSessionId is null)
            throw new RequestFailureException(404, "Suggestion is unavailable.");

        // Exact same frozen, one-line-per-segment prefix as the automatic worker.
        var text = new StringBuilder();
        if (!room.UseIncrementalAiTranscript)
        {
            var rows = await (from s in db.MeetingTranscriptSegments.AsNoTracking()
                              join p in db.MeetingParticipants.AsNoTracking() on s.ParticipantId equals p.Id
                              where s.CompanyId == room.CompanyId && s.MeetingRoomId == id &&
                                  s.SequenceNumber <= room.AiAnalyzedSequence &&
                                  p.CompanyId == room.CompanyId && p.MeetingRoomId == id
                              orderby s.SequenceNumber
                              select new { s.SequenceNumber, s.Text, p.DisplayName }).Take(20001).ToListAsync(ct);
            long count = 0;
            foreach (var row in rows)
            {
                if (row.SequenceNumber != ++count || count > 20000)
                    throw new RequestFailureException(409, "Transcript is not available.");
                if (text.Length != 0) text.Append('\n');
                text.Append(OneLine(row.DisplayName)).Append(": ").Append(OneLine(row.Text));
                if (text.Length > 400000)
                    throw new RequestFailureException(409, "Transcript exceeds the current analysis limit.");
            }
            if (count != room.AiAnalyzedSequence)
                throw new RequestFailureException(409, "Transcript is not available.");

        }
        var session = room.AiSessionId ?? $"room-{Guid.NewGuid():N}";
        Guid? operationId = options.Value.EnableMeetingOperationRecovery ? Guid.NewGuid() : null;
        var claimed = await db.MeetingRooms.Where(x => x.CompanyId == room.CompanyId && x.Id == id &&
            x.HostEmployeeId == room.HostEmployeeId && x.Status == MeetingRoomStatus.Active &&
            !x.AiAnalysisInFlight && x.ProcessingStatus != MeetingProcessingStatus.Failed &&
            x.AiSessionId == room.AiSessionId && x.AiAnalyzedSequence == room.AiAnalyzedSequence &&
            x.NextTranscriptSequence == room.NextTranscriptSequence)
            .ExecuteUpdateAsync(u => u.SetProperty(x => x.AiAnalysisInFlight, true)
                .SetProperty(x => x.AiSessionId, session)
                .SetProperty(x => x.AiOperationId, operationId)
                .SetProperty(x => x.AiOperationKind, operationId == null ? null : action)
                .SetProperty(x => x.AiOperationStage, operationId == null ? null : "start")
                .SetProperty(x => x.AiOperationThroughSequence, operationId == null ? (long?)null : room.AiAnalyzedSequence)
                .SetProperty(x => x.AiOperationCheckedAtUtc, (DateTime?)null)
                .SetProperty(x => x.AiLastAttemptAtUtc, DateTime.UtcNow)
                .SetProperty(x => x.AiAnalysisError, (string?)null)
                .SetProperty(x => x.ProcessingStatus, MeetingProcessingStatus.Running), ct);
        if (claimed != 1)
            throw new RequestFailureException(409, "Meeting analysis changed. Reload and retry.");

        bool remoteMutationStarted = false;
        bool acknowledged = false;
        MeetingCopilotActionResponse output;
        try
        {
            var current = await RequireAsync(id, ct);
            if (current.Status != MeetingRoomStatus.Active || current.AiSessionId != session)
                throw new RequestFailureException(409, "Meeting changed.");
            var path = SessionPath(session);
            var allowed = new[] { room.ProjectId };
            remoteMutationStarted = true;
            using var started = await SendAsync(HttpMethod.Put, path, MeetingTranscriptProtocol.StartPayload(room),
                ct, MeetingOperationProtocol.Key(operationId, "start"));
            ValidateView(started.RootElement, room, session);
            MeetingResultValidator.LiveView(started.RootElement, session, room.ProjectId);
            if (!Match(started.RootElement, "status", "live") || !MeetingTranscriptProtocol.MatchesMode(room, started.RootElement))
                throw new RequestFailureException(409, "Meeting AI session has ended.");
            var evidenceScope = await access.EvidenceAsync(current, ct);
            if (dismiss is not null && (!Match(started.RootElement, "evidenceScopeId", evidenceScope.ScopeId) ||
                !Suggestions(started.RootElement).EnumerateArray().Any(x => Match(x, "id", dismiss))))
            {
                acknowledged = true;
                throw new RequestFailureException(404, "Suggestion is unavailable.");
            }
            current = await RequireAsync(id, ct);
            if (current.Status != MeetingRoomStatus.Active)
            {
                acknowledged = true;
                throw new RequestFailureException(409, "Meeting changed.");
            }

            await MeetingOperationProtocol.AdvanceAsync(db, room, session, operationId, ct);
            var suffix = action == "wrap-up" ? "/wrap-up" : "/assist";
            object payload;
            if (room.UseIncrementalAiTranscript)
            {
                var reference = MeetingTranscriptProtocol.Reference(room, 0, room.AiAnalyzedSequence);
                payload = action == "wrap-up"
                    ? (object)new { companyId = room.CompanyId, allowedProjects = allowed, evidenceScope, transcriptRef = reference }
                    : new { companyId = room.CompanyId, allowedProjects = allowed, evidenceScope, transcriptRef = reference,
                        question, dismiss = dismiss is null ? Array.Empty<string>() : new[] { dismiss } };
            }
            else
                payload = action == "wrap-up"
                    ? (object)new { companyId = room.CompanyId, allowedProjects = allowed, evidenceScope, transcript = text.ToString() }
                    : new { companyId = room.CompanyId, allowedProjects = allowed, evidenceScope, transcript = text.ToString(),
                        question, dismiss = dismiss is null ? Array.Empty<string>() : new[] { dismiss } };
            using var result = await SendAsync(HttpMethod.Post, path + suffix, payload, ct, MeetingOperationProtocol.Key(operationId, "apply"));
            var root = result.RootElement;
            MeetingResultValidator.LiveSuggestions(root, room.AiAnalyzedSequence);
            if (room.UseIncrementalAiTranscript && !MeetingTranscriptProtocol.ExactSequence(root, "processedThroughSequence", room.AiAnalyzedSequence))
                throw new RequestFailureException(503, "Invalid transcript acknowledgement.");
            var suggestions = Suggestions(root);
            JsonElement? answer = root.TryGetProperty("answer", out var value) && value.ValueKind != JsonValueKind.Null
                ? value.Clone() : null;
            if (!Match(root, "evidenceScopeId", evidenceScope.ScopeId))
                throw MeetingResultValidator.Invalid();
            output = new(suggestions, answer, evidenceScope.ScopeId);
            acknowledged = true;
        }
        catch
        {
            await ReleaseAsync(room, session, operationId, remoteMutationStarted && !acknowledged, CancellationToken.None);
            throw;
        }
        await ReleaseAsync(room, session, operationId, false, CancellationToken.None);
        // A permission change while the model was running must not disclose content.
        var latest = await RequireAsync(id, ct);
        if (latest.AiSessionId != session || output.EvidenceScopeId != (await access.EvidenceAsync(latest, ct)).ScopeId)
            throw new RequestFailureException(409, "Meeting evidence access changed. Reload.");
        return output;
    }

    private async Task ReleaseAsync(MeetingRoom room, string session, Guid? operationId, bool uncertain, CancellationToken ct)
    {
        using var timeout = CancellationTokenSource.CreateLinkedTokenSource(ct);
        timeout.CancelAfter(TimeSpan.FromSeconds(8));
        var query = db.MeetingRooms.IgnoreQueryFilters().Where(x => x.Id == room.Id &&
            x.CompanyId == room.CompanyId && x.AiSessionId == session && x.AiAnalysisInFlight && x.AiOperationId == operationId);
        if (uncertain)
            await query.ExecuteUpdateAsync(u => u.SetProperty(x => x.ProcessingStatus, MeetingProcessingStatus.Failed)
                .SetProperty(x => x.AiAnalysisError, "Live analysis needs reconciliation."), timeout.Token);
        else
            await query.ExecuteUpdateAsync(u => u.SetProperty(x => x.AiAnalysisInFlight, false)
                    .SetProperty(x => x.AiOperationId, (Guid?)null)
                    .SetProperty(x => x.AiOperationKind, (string?)null)
                    .SetProperty(x => x.AiOperationStage, (string?)null)
                    .SetProperty(x => x.AiOperationThroughSequence, (long?)null)
                    .SetProperty(x => x.AiOperationCheckedAtUtc, (DateTime?)null), timeout.Token);
    }

    private async Task<MeetingRoom> RequireAsync(Guid id, CancellationToken ct) =>
        await access.ResolveAsync(tenant.CompanyId, employee.EmployeeId, id, ct)
        ?? throw new RequestFailureException(403, "Private meeting copilot access is not permitted.");

    private void EnsureConfigured()
    {
        var cfg = options.Value;
        if (!cfg.EnableMeetingContract || string.IsNullOrWhiteSpace(cfg.BaseUrl) || string.IsNullOrWhiteSpace(cfg.ApiKey))
            throw new RequestFailureException(503, "Meeting AI is unavailable.");
    }

    private async Task<JsonDocument> SendAsync(HttpMethod method, string path, object? payload, CancellationToken ct, string? operationKey = null)
    {
        EnsureConfigured();
        var cfg = options.Value;
        using var client = clients.CreateClient("SynTrace.LiveRoomAnalysis");
        client.Timeout = Timeout.InfiniteTimeSpan;
        client.MaxResponseContentBufferSize = 4 * 1024 * 1024;
        using var request = new HttpRequestMessage(method, cfg.BaseUrl.TrimEnd('/') + path);
        if (payload is not null) request.Content = JsonContent.Create(payload);
        request.Headers.Add("X-Internal-Api-Key", cfg.ApiKey);
        request.Headers.Add("X-Correlation-Id", Guid.NewGuid().ToString("N"));
        if (operationKey is not null) request.Headers.Add("X-Meeting-Operation-Id", operationKey);
        using var timeout = CancellationTokenSource.CreateLinkedTokenSource(ct);
        timeout.CancelAfter(TimeSpan.FromSeconds(Math.Clamp(cfg.TimeoutSeconds, 1, 180)));
        try
        {
            using var response = await client.SendAsync(request, timeout.Token);
            if (!response.IsSuccessStatusCode)
                throw new RequestFailureException((int)response.StatusCode is 404 or 409 or 429
                    ? (int)response.StatusCode : 503, "Meeting AI is unavailable.");
            return JsonDocument.Parse(await response.Content.ReadAsByteArrayAsync(timeout.Token));
        }
        catch (Exception ex) when (ex is HttpRequestException or JsonException ||
            (ex is OperationCanceledException && !ct.IsCancellationRequested))
        {
            throw new RequestFailureException(503, "Meeting AI is unavailable.");
        }
    }

    private static string SessionPath(string id) =>
        id.StartsWith("room-", StringComparison.Ordinal) && Guid.TryParseExact(id[5..], "N", out _)
            ? "/live-sessions/" + id : throw new RequestFailureException(503, "Invalid meeting session.");
    private static string Query(MeetingRoom room) => "?companyId=" + Uri.EscapeDataString(room.CompanyId) +
        "&allowedProjects=" + Uri.EscapeDataString(room.ProjectId);
    private static void ValidateView(JsonElement root, MeetingRoom room, string session)
    {
        if (!Match(root, "sessionId", session) || !Match(root, "projectKey", room.ProjectId, StringComparison.OrdinalIgnoreCase))
            throw new RequestFailureException(503, "Invalid meeting AI response.");
    }
    private static JsonElement Suggestions(JsonElement root) =>
        root.ValueKind == JsonValueKind.Object && root.TryGetProperty("suggestions", out var values) &&
        values.ValueKind == JsonValueKind.Array ? values.Clone()
            : throw new RequestFailureException(503, "Invalid meeting AI response.");
    private static bool Match(JsonElement root, string key, string value, StringComparison comparison = StringComparison.Ordinal) =>
        root.ValueKind == JsonValueKind.Object && root.TryGetProperty(key, out var field) &&
        field.ValueKind == JsonValueKind.String && string.Equals(field.GetString(), value, comparison);
    private static string OneLine(string value) =>
        new string(value.Select(c => char.IsControl(c) || c is '\u2028' or '\u2029' ? ' ' : c).ToArray()).Trim();
}
