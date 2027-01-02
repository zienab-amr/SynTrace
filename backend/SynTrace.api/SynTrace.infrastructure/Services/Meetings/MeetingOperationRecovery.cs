using System.Text.Json;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.Options;
using SynTrace.Application.Contracts.Meetings;
using SynTrace.Domain.Entities;
using SynTrace.Domain.Enums;
using SynTrace.Infrastructure.Options;
using SynTrace.Infrastructure.Persistence.Context;
using SynTrace.Infrastructure.Services.Authorization;

namespace SynTrace.Infrastructure.Services.Meetings;

// Reconcile only exact, durable terminal acknowledgements. No automatic replay
// of a request whose outcome is unknown. Legacy requests have no operation ID.
public sealed class MeetingOperationRecovery(SynTraceDbContext db, LiveRoomCopilotAccess access,
    EmployeePermissionReader permissions, IHttpClientFactory clients, IOptions<AiServiceOptions> options)
{
    private bool Enabled => options.Value.EnableMeetingContract && options.Value.EnableMeetingOperationRecovery &&
        !string.IsNullOrWhiteSpace(options.Value.BaseUrl) && !string.IsNullOrWhiteSpace(options.Value.ApiKey);

    // Only a lookup of the durable result gets the shorter delay. Keep the
    // original grace period for active rooms and the final submission itself.
    private static IQueryable<MeetingRoom> Due(IQueryable<MeetingRoom> rooms, DateTime now)
    {
        var stale = now.AddMinutes(-7);
        var sealedCutoff = now.AddSeconds(-10);
        var poll = now.AddSeconds(-30);
        return rooms.Where(x => x.AiAnalysisInFlight && x.AiOperationId != null &&
            (x.AiOperationCheckedAtUtc == null || x.AiOperationCheckedAtUtc <= poll) &&
            (x.AiLastAttemptAtUtc <= stale ||
             (x.AiLastAttemptAtUtc <= sealedCutoff && x.Status == MeetingRoomStatus.Ended &&
              x.CaptureSealedAtUtc != null && x.FinalizationAttemptAtUtc == null &&
              x.AnalysisSourceId == null && x.ProcessingStatus != MeetingProcessingStatus.Completed &&
              (x.AiOperationStage == "start" || x.AiOperationStage == "apply") &&
              (x.AiOperationKind == "automatic" || x.AiOperationKind == "ask" ||
               x.AiOperationKind == "dismiss" || x.AiOperationKind == "wrap-up"))));
    }

    public Task<Guid[]> PendingAsync(CancellationToken ct)
    {
        if (!Enabled) return Task.FromResult(Array.Empty<Guid>());
        return Due(db.MeetingRooms.IgnoreQueryFilters().AsNoTracking(), DateTime.UtcNow)
            .OrderBy(x => x.AiOperationCheckedAtUtc).ThenBy(x => x.Id)
            .Select(x => x.Id).Take(24).ToArrayAsync(ct);
    }

    public async Task RecoverAsync(Guid id, CancellationToken ct)
    {
        if (!Enabled) return;
        var room = await db.MeetingRooms.IgnoreQueryFilters().AsNoTracking().SingleOrDefaultAsync(x => x.Id == id, ct);
        if (room is null || !room.AiAnalysisInFlight || room.AiOperationId is not Guid operation ||
            room.AiSessionId is not string session || !session.StartsWith("room-", StringComparison.Ordinal) ||
            !Guid.TryParseExact(session[5..], "N", out _) ||
            room.AiOperationStage is not ("start" or "apply") ||
            room.AiOperationKind is not ("automatic" or "ask" or "dismiss" or "wrap-up" or "end") ||
            room.AiOperationThroughSequence is not long through || through < 0 || through >= room.NextTranscriptSequence) return;
        var query = db.MeetingRooms.IgnoreQueryFilters().Where(x => x.Id == room.Id && x.CompanyId == room.CompanyId &&
            x.AiSessionId == session && x.AiAnalysisInFlight && x.AiOperationId == operation &&
            x.AiOperationStage == room.AiOperationStage && x.AiOperationKind == room.AiOperationKind &&
            x.AiOperationThroughSequence == through);
        var now = DateTime.UtcNow;
        if (await Due(query, now)
            .ExecuteUpdateAsync(u => u.SetProperty(x => x.AiOperationCheckedAtUtc, now), ct) != 1) return;
        if (!await AuthorizedAsync(room, ct)) return;

        var key = MeetingOperationProtocol.Key(operation, room.AiOperationStage)!;
        var action = room.AiOperationStage == "start" ? "start" :
            room.AiOperationKind is "automatic" or "ask" or "dismiss" ? "assist" : room.AiOperationKind;
        using var client = clients.CreateClient("SynTrace.LiveRoomAnalysis");
        client.Timeout = Timeout.InfiniteTimeSpan;
        client.MaxResponseContentBufferSize = 24 * 1024 * 1024;
        using var request = new HttpRequestMessage(HttpMethod.Get, options.Value.BaseUrl.TrimEnd('/') +
            "/live-sessions/" + session + "/operations/" + key +
            "?companyId=" + Uri.EscapeDataString(room.CompanyId) +
            "&allowedProjects=" + Uri.EscapeDataString(room.ProjectId));
        request.Headers.Add("X-Internal-Api-Key", options.Value.ApiKey);
        using var timeout = CancellationTokenSource.CreateLinkedTokenSource(ct);
        timeout.CancelAfter(TimeSpan.FromSeconds(15));
        using var response = await client.SendAsync(request, timeout.Token);
        if (!response.IsSuccessStatusCode) return; // 404/timeout is not proof of non-execution.
        using var doc = JsonDocument.Parse(await response.Content.ReadAsByteArrayAsync(timeout.Token));
        var root = doc.RootElement;
        if (!Match(root, "operationId", key) || !Match(root, "sessionId", session) ||
            !Match(root, "companyId", room.CompanyId) || !Match(root, "projectKey", room.ProjectId) ||
            !Match(root, "action", action)) return;
        if (!await AuthorizedAsync(room, ct)) return;

        // failed is actionable only when the AI explicitly guarantees the
        // operation is terminal, quiescent, and committed no side effects.
        if (Match(root, "status", "failed") && root.TryGetProperty("safeToRetry", out var safe) &&
            safe.ValueKind == JsonValueKind.True)
        {
            await ReleaseAsync(query, room, false, false, null, ct);
            return;
        }
        if (!Match(root, "status", "completed") || !root.TryGetProperty("result", out var result) ||
            result.ValueKind != JsonValueKind.Object) return;

        if (room.AiOperationStage == "start")
        {
            MeetingResultValidator.LiveView(result, session, room.ProjectId);
            if (!Match(result, "sessionId", session) || !Match(result, "projectKey", room.ProjectId) ||
                !MeetingTranscriptProtocol.MatchesMode(room, result)) return;
            if (room.AiOperationKind == "end" && Match(result, "status", "ended"))
            {
                if (!TrySource(result, room, out var existingSource)) return;
                await ReleaseAsync(query, room, true, true, existingSource, ct);
            }
            else if (Match(result, "status", "live"))
                await ReleaseAsync(query, room, true, false, null, ct);
            return;
        }
        if (room.AiOperationKind == "end")
        {
            if (!TrySource(result, room, out var source)) return;
            await ReleaseAsync(query, room, true, true, source, ct);
            return;
        }
        MeetingResultValidator.LiveSuggestions(result, through);
        if (!result.TryGetProperty("suggestions", out var suggestions) || suggestions.ValueKind != JsonValueKind.Array) return;
        if (room.UseIncrementalAiTranscript && !MeetingTranscriptProtocol.ExactSequence(result, "processedThroughSequence", through)) return;
        if (room.AiOperationKind == "automatic" && !MeetingTranscriptProtocol.AcknowledgesAnalysis(room, result, through)) return;
        await ReleaseAsync(query, room, true, true, null, ct);
    }

    private async Task<bool> AuthorizedAsync(MeetingRoom room, CancellationToken ct)
    {
        if (await access.ResolveAsync(room.CompanyId, room.HostEmployeeId, room.Id, ct) is null) return false;
        if (room.AiOperationKind != "end" || room.NextTranscriptSequence <= 1) return true;
        var grants = await permissions.LoadAsync(room.CompanyId, room.HostEmployeeId, ct);
        return grants is not null && grants.Allows(MeetingPermission.Create) && grants.Allows(MeetingPermission.ReadPending);
    }

    private static bool TrySource(JsonElement result, MeetingRoom room, out string? source)
    {
        source = null;
        if (!Match(result, "sessionId", room.AiSessionId!) || !Match(result, "status", "ended") ||
            (room.UseIncrementalAiTranscript && !MeetingTranscriptProtocol.ExactSequence(result, "transcriptThroughSequence", room.NextTranscriptSequence - 1))) return false;
        if (result.TryGetProperty("sourceId", out var value) && value.ValueKind == JsonValueKind.String)
            source = value.GetString();
        return room.NextTranscriptSequence > 1 ? source == "live-" + room.AiSessionId : source is null;
    }

    private static Task<int> ReleaseAsync(IQueryable<MeetingRoom> query, MeetingRoom room, bool succeeded,
        bool applied, string? source, CancellationToken ct)
    {
        var final = room.AiOperationKind == "end";
        var advance = succeeded && applied && room.AiOperationKind == "automatic";
        var finalApplied = succeeded && applied && final;
        // Safe terminal failure or start-only success can restart with a new
        // operation ID. A recovered interactive request is never replayed.
        var note = !succeeded ? "Previous AI operation failed safely; retry if needed."
            : !applied ? "Previous AI session initialization recovered; retry action if needed."
            : room.AiOperationKind == "ask" ? "Previous question completed; refresh copilot." : null;
        return query.ExecuteUpdateAsync(u => u.SetProperty(x => x.AiAnalysisInFlight, false)
            .SetProperty(x => x.AiRecoveredOperationId, x => succeeded && applied && room.AiOperationKind == "ask" ? room.AiOperationId : x.AiRecoveredOperationId)
            .SetProperty(x => x.AiOperationId, (Guid?)null)
            .SetProperty(x => x.AiOperationKind, (string?)null)
            .SetProperty(x => x.AiOperationStage, (string?)null)
            .SetProperty(x => x.AiOperationThroughSequence, (long?)null)
            .SetProperty(x => x.AiOperationCheckedAtUtc, (DateTime?)null)
            .SetProperty(x => x.AiAnalyzedSequence, x => advance ? room.AiOperationThroughSequence!.Value : x.AiAnalyzedSequence)
            .SetProperty(x => x.AnalysisSourceId, x => finalApplied ? source : x.AnalysisSourceId)
            .SetProperty(x => x.FinalizationAttemptAtUtc, x => final && !finalApplied ? null : x.FinalizationAttemptAtUtc)
            .SetProperty(x => x.ProcessingStatus, x => x.Status == MeetingRoomStatus.Ended
                ? finalApplied && source == null ? MeetingProcessingStatus.Completed : MeetingProcessingStatus.Finalizing
                : MeetingProcessingStatus.Running)
            .SetProperty(x => x.AiAnalysisError, note)
            .SetProperty(x => x.AiLastAttemptAtUtc, DateTime.UtcNow), ct);
    }

    private static bool Match(JsonElement root, string key, string value) =>
        root.ValueKind == JsonValueKind.Object && root.TryGetProperty(key, out var field) &&
        field.ValueKind == JsonValueKind.String && field.GetString() == value;
}
