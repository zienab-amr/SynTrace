using System.Data;
using System.Globalization;
using System.Net;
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
using SynTrace.Infrastructure.Services.Authorization;

namespace SynTrace.Infrastructure.Services.Meetings;

public sealed class LiveRoomFinalizationProcessor(SynTraceDbContext db, ICurrentTenant tenant,
    ICurrentEmployee employee, LiveRoomCopilotAccess access, EmployeePermissionReader permissions,
    IHttpClientFactory clients, IOptions<AiServiceOptions> options)
{
    // The existing AI extraction pipeline defaults to 150k characters.
    // Never silently truncate the source; the original segments stay in SQL.
    private const int MaxSource = 150_000;

    public async Task<MeetingFinalizationState> ReadStateAsync(Guid id, CancellationToken ct)
    {
        var room = await access.ResolveAsync(tenant.CompanyId, employee.EmployeeId, id, ct)
            ?? throw new RequestFailureException(403, "Private meeting finalization access is not permitted.");
        var grants = await permissions.LoadAsync(room.CompanyId, room.HostEmployeeId, ct);
        // A lost live response can set Failed while its durable operation is still
        // being checked. Keep status-only clients polling through the first stale
        // scan, including the interval before capture is sealed. Never mask a
        // terminal extraction failure or a legacy operation with no key.
        var reconciling = room.ProcessingStatus == MeetingProcessingStatus.Failed &&
            room.Status == MeetingRoomStatus.Ended && room.FinalizationAttemptAtUtc is null &&
            room.AnalysisSourceId is null && room.AiAnalysisInFlight && room.AiOperationId is not null &&
            room.AiOperationStage is "start" or "apply" &&
            room.AiOperationKind is "automatic" or "ask" or "dismiss" or "wrap-up" &&
            room.EndedAtUtc > DateTime.UtcNow.AddMinutes(-8) &&
            Configured() && options.Value.EnableMeetingOperationRecovery;
        var status = reconciling ? MeetingProcessingStatus.Finalizing : room.ProcessingStatus;
        return new(room.Id, room.Status.ToString(), status.ToString(),
            room.NextTranscriptSequence - 1,
            room.CaptureSealedAtUtc is DateTime sealedAt ? Utc(sealedAt) : null,
            room.CaptureIncomplete, grants?.Allows(MeetingPermission.ReadPending) == true ? room.AnalysisSourceId : null,
            room.AiAnalysisInFlight, reconciling ? null : room.AiAnalysisError);
    }

    public Task<Guid[]> PendingAsync(CancellationToken ct)
    {
        var cutoff = DateTime.UtcNow.AddSeconds(-10);
        var drainCutoff = DateTime.UtcNow.AddSeconds(-90);
        return db.MeetingRooms.IgnoreQueryFilters().AsNoTracking()
            .Where(x => x.Status == MeetingRoomStatus.Ended &&
                ((x.CaptureSealedAtUtc == null && x.EndedAtUtc <= drainCutoff) ||
                 (x.CaptureSealedAtUtc != null && !(x.AiAnalysisInFlight && x.AiOperationId != null) && x.ProcessingStatus != MeetingProcessingStatus.Completed &&
                  (x.FinalizationAttemptAtUtc == null && (!x.AiAnalysisInFlight ||
                    (x.AiLastAttemptAtUtc == null || x.AiLastAttemptAtUtc <= DateTime.UtcNow.AddMinutes(-5))) ||
                   x.ProcessingStatus == MeetingProcessingStatus.Finalizing &&
                    (!x.AiAnalysisInFlight || x.FinalizationAttemptAtUtc <= DateTime.UtcNow.AddMinutes(-7)) ||
                   x.AnalysisSourceId != null && x.ProcessingStatus == MeetingProcessingStatus.Failed ||
                   x.FinalizationAttemptAtUtc != null && x.AiAnalysisInFlight &&
                     x.ProcessingStatus != MeetingProcessingStatus.Failed &&
                     x.FinalizationAttemptAtUtc <= DateTime.UtcNow.AddMinutes(-7)))) &&
                (x.AiLastAttemptAtUtc == null || x.AiLastAttemptAtUtc <= cutoff))
            .OrderBy(x => x.AiLastAttemptAtUtc).ThenBy(x => x.Id).Select(x => x.Id).Take(16).ToArrayAsync(ct);
    }

    public async Task ProcessAsync(Guid id, CancellationToken ct)
    {
        await using (var tx = await db.Database.BeginTransactionAsync(IsolationLevel.Serializable, ct))
        {
            var sealing = await db.MeetingRooms.IgnoreQueryFilters().SingleOrDefaultAsync(x => x.Id == id, ct);
            if (sealing is null || sealing.Status != MeetingRoomStatus.Ended) return;
            if (sealing.CaptureSealedAtUtc is null)
            {
                if (sealing.EndedAtUtc is not DateTime end || end.AddSeconds(90) > DateTime.UtcNow) return;
                // No acknowledgement: preserve all accepted speech, but label
                // the capture incomplete if capture was expected.
                var expected = await db.MeetingParticipants.IgnoreQueryFilters().AnyAsync(x =>
                    x.CompanyId == sealing.CompanyId && x.MeetingRoomId == id &&
                    (x.Kind == MeetingParticipantKind.TranscriptionWorker || x.TranscriptionConsentAtUtc != null), ct);
                await MeetingCaptureSeal.SealAsync(db, sealing, expected, ct);
            }
            await tx.CommitAsync(ct);
        }
        db.ChangeTracker.Clear();
        var room = await db.MeetingRooms.IgnoreQueryFilters().AsNoTracking().SingleOrDefaultAsync(x => x.Id == id, ct);
        if (room is null || room.Status != MeetingRoomStatus.Ended || room.CaptureSealedAtUtc is null ||
            room.ProcessingStatus == MeetingProcessingStatus.Completed) return;

        // A protocol-aware operation must be reconciled by its exact ID,
        // not inferred from a potentially stale session view.
        if (room.AiAnalysisInFlight && room.AiOperationId != null) return;

        if (room.FinalizationAttemptAtUtc is not null)
        {
            if ((room.ProcessingStatus == MeetingProcessingStatus.Finalizing ||
                 room.AnalysisSourceId != null && room.ProcessingStatus == MeetingProcessingStatus.Failed) &&
                (!room.AiAnalysisInFlight || room.FinalizationAttemptAtUtc <= DateTime.UtcNow.AddMinutes(-7)))
                await ObserveAsync(room, ct);
            return;
        }
        if (room.AiAnalysisInFlight)
        {
            // A live/interactive AI request has not yet acknowledged completion.
            // Never call /end concurrently with it.
            if (room.AiLastAttemptAtUtc is null || room.AiLastAttemptAtUtc < DateTime.UtcNow.AddMinutes(-5))
                await MarkUnstartedAsync(room, "Previous live analysis requires reconciliation.", ct);
            return;
        }
        var hasTranscript = room.NextTranscriptSequence > 1;
        if (!hasTranscript && room.AiSessionId is null)
        {
            await db.MeetingRooms.IgnoreQueryFilters().Where(x => x.Id == id && x.CompanyId == room.CompanyId &&
                x.FinalizationAttemptAtUtc == null && !x.AiAnalysisInFlight)
                .ExecuteUpdateAsync(u => u.SetProperty(x => x.ProcessingStatus, MeetingProcessingStatus.Completed)
                    .SetProperty(x => x.AiAnalysisError, (string?)null), ct);
            return;
        }
        if (!await AuthorizedAsync(room, hasTranscript, ct))
        {
            await MarkUnstartedAsync(room, "Final meeting analysis is not authorized.", ct);
            return;
        }
        if (!Configured() || (room.UseIncrementalAiTranscript && !options.Value.EnableMeetingOperationRecovery)) return;

        var text = new StringBuilder();
        if (!room.UseIncrementalAiTranscript)
        {
            var rows = await (from s in db.MeetingTranscriptSegments.IgnoreQueryFilters().AsNoTracking()
                              join p in db.MeetingParticipants.IgnoreQueryFilters().AsNoTracking() on s.ParticipantId equals p.Id
                              where s.CompanyId == room.CompanyId && s.MeetingRoomId == id &&
                                  p.CompanyId == room.CompanyId && p.MeetingRoomId == id
                              orderby s.SequenceNumber
                              select new { s.SequenceNumber, s.Text, p.DisplayName }).Take(20001).ToListAsync(ct);
            long count = 0;
            foreach (var row in rows)
            {
                if (row.SequenceNumber != ++count || count > 20000)
                {
                    await MarkUnstartedAsync(room, "Final transcript has a sequence gap or exceeds the analysis limit.", ct);
                    return;
                }
                if (text.Length != 0) text.Append('\n');
                text.Append(OneLine(row.DisplayName)).Append(": ").Append(OneLine(row.Text));
                if (text.Length > MaxSource)
                {
                    await MarkUnstartedAsync(room, "Final transcript exceeds 150000 characters; full transcript is preserved.", ct);
                    return;
                }
            }
            if (count != room.NextTranscriptSequence - 1)
            {
                await MarkUnstartedAsync(room, "Final transcript sequence is incomplete.", ct);
                return;
            }

        }
        var session = room.AiSessionId ?? $"room-{Guid.NewGuid():N}";
        Guid? operationId = options.Value.EnableMeetingOperationRecovery ? Guid.NewGuid() : null;
        var now = DateTime.UtcNow;
        var claimed = await db.MeetingRooms.IgnoreQueryFilters().Where(x =>
            x.Id == id && x.CompanyId == room.CompanyId && x.Status == MeetingRoomStatus.Ended &&
            x.CaptureSealedAtUtc != null && !x.AiAnalysisInFlight && x.FinalizationAttemptAtUtc == null &&
            x.NextTranscriptSequence == room.NextTranscriptSequence && x.AiSessionId == room.AiSessionId)
            .ExecuteUpdateAsync(u => u.SetProperty(x => x.AiSessionId, session)
                .SetProperty(x => x.AiOperationId, operationId)
                .SetProperty(x => x.AiOperationKind, operationId == null ? null : "end")
                .SetProperty(x => x.AiOperationStage, operationId == null ? null : "start")
                .SetProperty(x => x.AiOperationThroughSequence, operationId == null ? (long?)null : room.NextTranscriptSequence - 1)
                .SetProperty(x => x.AiOperationCheckedAtUtc, (DateTime?)null)
                .SetProperty(x => x.AiAnalysisInFlight, true)
                .SetProperty(x => x.FinalizationAttemptAtUtc, now)
                .SetProperty(x => x.AiLastAttemptAtUtc, now)
                .SetProperty(x => x.ProcessingStatus, MeetingProcessingStatus.Finalizing)
                .SetProperty(x => x.AiAnalysisError, (string?)null), ct);
        if (claimed != 1) return;
        room.AiSessionId = session;
        room.FinalizationAttemptAtUtc = now;

        try
        {
            if (!await AuthorizedAsync(room, hasTranscript, ct))
            {
                await FailAsync(room, "Final meeting permissions changed.", false, ct);
                return;
            }
            var path = SessionPath(session);
            var allowed = new[] { room.ProjectId };
            using var view = await SendAsync(HttpMethod.Put, path, MeetingTranscriptProtocol.StartPayload(room),
                ct, MeetingOperationProtocol.Key(operationId, "start"));
            ValidateView(view.RootElement, room);
            if (!MeetingTranscriptProtocol.MatchesMode(room, view.RootElement))
                throw new InvalidOperationException("Invalid transcript mode.");
            if (Match(view.RootElement, "status", "ended"))
            {
                await RecordEndedAsync(room, view.RootElement, hasTranscript, ct);
                return;
            }
            if (!Match(view.RootElement, "status", "live"))
                throw new InvalidOperationException("Unexpected AI session status.");
            if (!await AuthorizedAsync(room, hasTranscript, ct))
            {
                await FailAsync(room, "Final meeting permissions changed.", false, ct);
                return;
            }
            await MeetingOperationProtocol.AdvanceAsync(db, room, session, operationId, ct);
            var date = (room.StartedAtUtc ?? room.CreatedAtUtc).ToString("yyyy-MM-dd", CultureInfo.InvariantCulture);
            object payload = room.UseIncrementalAiTranscript
                ? (object)new { companyId = room.CompanyId, allowedProjects = allowed,
                    transcriptRef = MeetingTranscriptProtocol.Reference(room, 0, room.NextTranscriptSequence - 1),
                    meetingDate = date, createdBy = room.HostEmployeeId, captureIncomplete = room.CaptureIncomplete }
                : new { companyId = room.CompanyId, allowedProjects = allowed, transcript = hasTranscript ? text.ToString() : null,
                    meetingDate = date, createdBy = room.HostEmployeeId };
            using var ended = await SendAsync(HttpMethod.Post, path + "/end", payload, ct, MeetingOperationProtocol.Key(operationId, "apply"));
            await RecordEndedAsync(room, ended.RootElement, hasTranscript, ct);
        }
        catch (Exception) when (!ct.IsCancellationRequested)
        {
            // /end may already have created a processing source. Never submit
            // it again blindly: observation is safe, replay can restart review.
            await Current(room).ExecuteUpdateAsync(u => u.SetProperty(x => x.AiAnalysisError,
                "Final analysis acknowledgement is uncertain; checking remote state."), ct);
        }
    }

    private async Task ObserveAsync(MeetingRoom room, CancellationToken ct)
    {
        if (!Configured()) return;
        // Prevent another replica from polling the same row concurrently.
        var cutoff = DateTime.UtcNow.AddSeconds(-10);
        if (await Current(room).Where(x => (x.ProcessingStatus == MeetingProcessingStatus.Finalizing ||
            x.AnalysisSourceId != null && x.ProcessingStatus == MeetingProcessingStatus.Failed) &&
            (x.AiLastAttemptAtUtc == null || x.AiLastAttemptAtUtc <= cutoff))
            .ExecuteUpdateAsync(u => u.SetProperty(x => x.AiLastAttemptAtUtc, DateTime.UtcNow), ct) != 1) return;
        if (!await AuthorizedAsync(room, room.NextTranscriptSequence > 1, ct))
        {
            await FailAsync(room, "Final meeting permissions changed.", room.AiAnalysisInFlight, ct);
            return;
        }
        try
        {
            if (room.AiAnalysisInFlight)
            {
                using var view = await SendAsync(HttpMethod.Get, SessionPath(room.AiSessionId!) + Query(room), null, ct);
                ValidateView(view.RootElement, room);
                if (Match(view.RootElement, "status", "ended"))
                    await RecordEndedAsync(room, view.RootElement, room.NextTranscriptSequence > 1, ct);
                else if (room.FinalizationAttemptAtUtc < DateTime.UtcNow.AddMinutes(-10))
                    await FailAsync(room, "Final submission requires reconciliation; no duplicate was submitted.", true, ct);
                return;
            }
            if (room.AnalysisSourceId is not string source)
            {
                await FailAsync(room, "Final source is unavailable.", false, ct);
                return;
            }
            using var result = await SendAsync(HttpMethod.Get, "/meetings/" + Uri.EscapeDataString(source) + Query(room), null, ct);
            var root = result.RootElement;
            MeetingResultValidator.Source(root, room.CompanyId, source, room.ProjectId);
            if (!Match(root, "sourceId", source) || !Match(root, "projectKey", room.ProjectId, StringComparison.OrdinalIgnoreCase))
                throw new InvalidOperationException("Invalid meeting source scope.");
            if (Match(root, "status", "pending_review") || Match(root, "status", "approved"))
                await Current(room).ExecuteUpdateAsync(u => u.SetProperty(x => x.ProcessingStatus, MeetingProcessingStatus.Completed)
                    .SetProperty(x => x.AiAnalysisError, (string?)null), ct);
            else if (Match(root, "status", "failed"))
            {
                if (room.ProcessingStatus != MeetingProcessingStatus.Failed ||
                    room.AiAnalysisError != "Meeting extraction failed; use the existing meeting retry flow.")
                    await FailAsync(room, "Meeting extraction failed; use the existing meeting retry flow.", false, ct);
            }
            else if (Match(root, "status", "processing"))
                await Current(room).Where(x => x.ProcessingStatus == MeetingProcessingStatus.Failed || x.AiAnalysisError != null)
                    .ExecuteUpdateAsync(u => u.SetProperty(x => x.ProcessingStatus, MeetingProcessingStatus.Finalizing)
                        .SetProperty(x => x.AiAnalysisError, (string?)null), ct);
            else
                throw new InvalidOperationException("Invalid meeting source status.");
        }
        catch (Exception) when (!ct.IsCancellationRequested)
        {
            if (room.AiAnalysisInFlight && room.FinalizationAttemptAtUtc < DateTime.UtcNow.AddMinutes(-10))
                await FailAsync(room, "Final submission requires reconciliation; no duplicate was submitted.", true, ct);
            else
                await Current(room).ExecuteUpdateAsync(u => u.SetProperty(x => x.AiAnalysisError,
                    "Final analysis state is temporarily unavailable."), ct);
        }
    }

    private async Task RecordEndedAsync(MeetingRoom room, JsonElement root, bool hasTranscript, CancellationToken ct)
    {
        var session = room.AiSessionId!;
        if (!Match(root, "sessionId", session) || !Match(root, "status", "ended") ||
            (room.UseIncrementalAiTranscript && !MeetingTranscriptProtocol.ExactSequence(root, "transcriptThroughSequence", room.NextTranscriptSequence - 1)))
            throw new InvalidOperationException("Invalid final meeting acknowledgement.");
        string? source = null;
        if (root.TryGetProperty("sourceId", out var prop) && prop.ValueKind == JsonValueKind.String)
            source = prop.GetString();
        if (hasTranscript ? source != "live-" + session : source is not null)
            throw new InvalidOperationException("Unexpected final meeting source.");
        await Current(room).Where(x => x.AiAnalysisInFlight)
            .ExecuteUpdateAsync(u => u.SetProperty(x => x.AnalysisSourceId, source)
                .SetProperty(x => x.AiAnalysisInFlight, false)
                    .SetProperty(x => x.AiOperationId, (Guid?)null)
                    .SetProperty(x => x.AiOperationKind, (string?)null)
                    .SetProperty(x => x.AiOperationStage, (string?)null)
                    .SetProperty(x => x.AiOperationThroughSequence, (long?)null)
                    .SetProperty(x => x.AiOperationCheckedAtUtc, (DateTime?)null)
                .SetProperty(x => x.ProcessingStatus, hasTranscript ? MeetingProcessingStatus.Finalizing : MeetingProcessingStatus.Completed)
                .SetProperty(x => x.AiAnalysisError, (string?)null), ct);
    }

    private IQueryable<MeetingRoom> Current(MeetingRoom room) => db.MeetingRooms.IgnoreQueryFilters().Where(x =>
        x.Id == room.Id && x.CompanyId == room.CompanyId && x.AiSessionId == room.AiSessionId &&
        x.FinalizationAttemptAtUtc == room.FinalizationAttemptAtUtc);

    private Task<int> MarkUnstartedAsync(MeetingRoom room, string error, CancellationToken ct) =>
        db.MeetingRooms.IgnoreQueryFilters().Where(x => x.Id == room.Id && x.CompanyId == room.CompanyId &&
            x.FinalizationAttemptAtUtc == null && x.AiAnalysisInFlight == room.AiAnalysisInFlight)
            .ExecuteUpdateAsync(u => u.SetProperty(x => x.FinalizationAttemptAtUtc, DateTime.UtcNow)
                .SetProperty(x => x.ProcessingStatus, MeetingProcessingStatus.Failed)
                .SetProperty(x => x.AiAnalysisError, error), ct);

    private Task<int> FailAsync(MeetingRoom room, string error, bool uncertain, CancellationToken ct) =>
        Current(room).ExecuteUpdateAsync(u => u.SetProperty(x => x.ProcessingStatus, MeetingProcessingStatus.Failed)
            .SetProperty(x => x.AiAnalysisError, error).SetProperty(x => x.AiAnalysisInFlight, uncertain)
                .SetProperty(x => x.AiOperationId, x => uncertain ? x.AiOperationId : null)
                .SetProperty(x => x.AiOperationKind, x => uncertain ? x.AiOperationKind : null)
                .SetProperty(x => x.AiOperationStage, x => uncertain ? x.AiOperationStage : null)
                .SetProperty(x => x.AiOperationThroughSequence, x => uncertain ? x.AiOperationThroughSequence : null), ct);

    private async Task<bool> AuthorizedAsync(MeetingRoom room, bool hasTranscript, CancellationToken ct)
    {
        if (await access.ResolveAsync(room.CompanyId, room.HostEmployeeId, room.Id, ct) is null) return false;
        var grants = await permissions.LoadAsync(room.CompanyId, room.HostEmployeeId, ct);
        return grants is not null && (!hasTranscript || grants.Allows(MeetingPermission.Create) &&
            grants.Allows(MeetingPermission.ReadPending));
    }

    private bool Configured() => options.Value.EnableMeetingContract &&
        !string.IsNullOrWhiteSpace(options.Value.BaseUrl) && !string.IsNullOrWhiteSpace(options.Value.ApiKey);

    private async Task<JsonDocument> SendAsync(HttpMethod method, string path, object? payload, CancellationToken ct, string? operationKey = null)
    {
        var cfg = options.Value;
        using var client = clients.CreateClient("SynTrace.LiveRoomAnalysis");
        client.Timeout = Timeout.InfiniteTimeSpan;
        client.MaxResponseContentBufferSize = 24 * 1024 * 1024;
        using var request = new HttpRequestMessage(method, cfg.BaseUrl.TrimEnd('/') + path);
        if (payload is not null) request.Content = JsonContent.Create(payload);
        request.Headers.Add("X-Internal-Api-Key", cfg.ApiKey);
        request.Headers.Add("X-Correlation-Id", Guid.NewGuid().ToString("N"));
        if (operationKey is not null) request.Headers.Add("X-Meeting-Operation-Id", operationKey);
        using var timeout = CancellationTokenSource.CreateLinkedTokenSource(ct);
        timeout.CancelAfter(TimeSpan.FromSeconds(Math.Clamp(cfg.TimeoutSeconds, 1, 180)));
        using var response = await client.SendAsync(request, timeout.Token);
        response.EnsureSuccessStatusCode();
        return JsonDocument.Parse(await response.Content.ReadAsByteArrayAsync(timeout.Token));
    }

    private static void ValidateView(JsonElement root, MeetingRoom room)
    {
        if (!Match(root, "sessionId", room.AiSessionId!) ||
            !Match(root, "projectKey", room.ProjectId, StringComparison.OrdinalIgnoreCase))
            throw new InvalidOperationException("Invalid live session scope.");
    }

    private static string SessionPath(string session) =>
        session.StartsWith("room-", StringComparison.Ordinal) && Guid.TryParseExact(session[5..], "N", out _)
            ? "/live-sessions/" + session : throw new InvalidOperationException("Invalid live session ID.");
    private static string Query(MeetingRoom room) => "?companyId=" + Uri.EscapeDataString(room.CompanyId) +
        "&allowedProjects=" + Uri.EscapeDataString(room.ProjectId);
    private static bool Match(JsonElement root, string key, string value, StringComparison comparison = StringComparison.Ordinal) =>
        root.ValueKind == JsonValueKind.Object && root.TryGetProperty(key, out var field) &&
        field.ValueKind == JsonValueKind.String && string.Equals(field.GetString(), value, comparison);
    private static DateTimeOffset Utc(DateTime value) => new(DateTime.SpecifyKind(value, DateTimeKind.Utc));
    private static string OneLine(string value) =>
        new string(value.Select(c => char.IsControl(c) || c is '\u2028' or '\u2029' ? ' ' : c).ToArray()).Trim();
}
