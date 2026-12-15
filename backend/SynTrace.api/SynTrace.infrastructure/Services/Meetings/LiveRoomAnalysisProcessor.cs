using System.Net.Http.Json;
using System.Text;
using System.Text.Json;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.Options;
using SynTrace.Application.Contracts.Meetings;
using SynTrace.Domain.Entities;
using SynTrace.Domain.Enums;
using SynTrace.Infrastructure.Integrations.GitHub;
using SynTrace.Infrastructure.Options;
using SynTrace.Infrastructure.Persistence.Context;
using SynTrace.Infrastructure.Services.Authorization;

namespace SynTrace.Infrastructure.Services.Meetings;

// SQL owns admission to an analysis attempt. The existing AI service owns
// suggestions and evidence. No user-provided transcript or identity is used.
public sealed class LiveRoomAnalysisProcessor(SynTraceDbContext db, EmployeePermissionReader permissions,
    ProjectIntegrationAccess projects, LiveRoomCopilotAccess access, IHttpClientFactory clients, IOptions<AiServiceOptions> options)
{
    private const int MaxTranscript = 400_000;
    private const int NewTextBudget = 5_800;
    private const int MaxRows = 20_000;

    public async Task<Guid[]> PendingAsync(CancellationToken ct)
    {
        if (!options.Value.EnableMeetingContract || string.IsNullOrWhiteSpace(options.Value.BaseUrl) ||
            string.IsNullOrWhiteSpace(options.Value.ApiKey))
            return [];
        var cutoff = DateTime.UtcNow.AddSeconds(-8);
        return await db.MeetingRooms.IgnoreQueryFilters().AsNoTracking()
            .Where(x => x.Status == MeetingRoomStatus.Active && !x.AiAnalysisInFlight &&
                (!x.UseIncrementalAiTranscript || options.Value.EnableMeetingOperationRecovery) &&
                x.ProcessingStatus != MeetingProcessingStatus.Failed &&
                x.NextTranscriptSequence > x.AiAnalyzedSequence + 1 &&
                (x.AiLastAttemptAtUtc == null || x.AiLastAttemptAtUtc <= cutoff))
            .OrderBy(x => x.AiLastAttemptAtUtc).ThenBy(x => x.Id)
            .Select(x => x.Id).Take(16).ToArrayAsync(ct);
    }

    public async Task ProcessAsync(Guid id, CancellationToken ct)
    {
        var room = await db.MeetingRooms.IgnoreQueryFilters().AsNoTracking()
            .SingleOrDefaultAsync(x => x.Id == id, ct);
        if (room is null || room.Status != MeetingRoomStatus.Active || room.AiAnalysisInFlight ||
            room.ProcessingStatus == MeetingProcessingStatus.Failed ||
            (room.UseIncrementalAiTranscript && !options.Value.EnableMeetingOperationRecovery) || !await AuthorizedAsync(room, ct))
            return;

        // Always render the same persisted prefix: one final segment per
        // line. Advance a bounded number of new lines so the existing agent
        // cannot silently discard a large backlog via its 6000-char window.
        var text = new StringBuilder();
        var through = 0L;
        if (room.UseIncrementalAiTranscript)
            through = Math.Min(room.NextTranscriptSequence - 1, room.AiAnalyzedSequence + 25);
        else
        {
            var rows = await (from s in db.MeetingTranscriptSegments.IgnoreQueryFilters().AsNoTracking()
                              join p in db.MeetingParticipants.IgnoreQueryFilters().AsNoTracking()
                                on s.ParticipantId equals p.Id
                              where s.CompanyId == room.CompanyId && s.MeetingRoomId == room.Id &&
                                  p.CompanyId == room.CompanyId && p.MeetingRoomId == room.Id
                              orderby s.SequenceNumber
                              select new { s.SequenceNumber, s.Text, p.DisplayName })
                .Take(MaxRows + 1).ToListAsync(ct);

            var fresh = 0;
            foreach (var row in rows)
            {
                if (row.SequenceNumber != through + 1) break;
                var line = $"{OneLine(row.DisplayName)}: {OneLine(row.Text)}";
                var extra = line.Length + (text.Length == 0 ? 0 : 1);
                if (row.SequenceNumber > room.AiAnalyzedSequence &&
                    (fresh + extra > NewTextBudget || text.Length + extra > MaxTranscript || through >= MaxRows))
                    break;
                if (text.Length + extra > MaxTranscript || through >= MaxRows) break;
                if (row.SequenceNumber > room.AiAnalyzedSequence) fresh += extra;
                if (text.Length != 0) text.Append('\n');
                text.Append(line);
                through = row.SequenceNumber;
            }
        }
        if (through <= room.AiAnalyzedSequence)
        {
            if (room.NextTranscriptSequence > room.AiAnalyzedSequence + 1)
                await FailUnclaimedAsync(room, "Transcript exceeds live analysis limit or has a sequence gap.", ct);
            return;
        }

        var session = room.AiSessionId ?? $"room-{Guid.NewGuid():N}";
        Guid? operationId = options.Value.EnableMeetingOperationRecovery ? Guid.NewGuid() : null;
        var claimed = await db.MeetingRooms.IgnoreQueryFilters()
            .Where(x => x.CompanyId == room.CompanyId && x.Id == room.Id &&
                x.Status == MeetingRoomStatus.Active && !x.AiAnalysisInFlight &&
                x.ProcessingStatus != MeetingProcessingStatus.Failed &&
                x.AiAnalyzedSequence == room.AiAnalyzedSequence && x.AiSessionId == room.AiSessionId)
            .ExecuteUpdateAsync(u => u.SetProperty(x => x.AiAnalysisInFlight, true)
                .SetProperty(x => x.AiSessionId, session)
                .SetProperty(x => x.AiOperationId, operationId)
                .SetProperty(x => x.AiOperationKind, operationId == null ? null : "automatic")
                .SetProperty(x => x.AiOperationStage, operationId == null ? null : "start")
                .SetProperty(x => x.AiOperationThroughSequence, operationId == null ? (long?)null : through)
                .SetProperty(x => x.AiOperationCheckedAtUtc, (DateTime?)null)
                .SetProperty(x => x.AiLastAttemptAtUtc, DateTime.UtcNow)
                .SetProperty(x => x.AiAnalysisError, (string?)null)
                .SetProperty(x => x.ProcessingStatus, MeetingProcessingStatus.Running), ct);
        if (claimed != 1) return;

        var uncertain = false;
        try
        {
            if (!await AuthorizedAsync(room, ct))
            {
                await FailClaimAsync(room, session, operationId, "Live analysis permission changed.", false, ct);
                return;
            }
            uncertain = true;
            var path = "/live-sessions/" + session;
            var project = room.ProjectId;
            var allowed = new[] { project };
            using var started = await SendAsync(HttpMethod.Put, path, MeetingTranscriptProtocol.StartPayload(room),
                ct, MeetingOperationProtocol.Key(operationId, "start"));
            MeetingResultValidator.LiveView(started.RootElement, session, room.ProjectId);
            if (!Match(started.RootElement, "sessionId", session) ||
                !Match(started.RootElement, "projectKey", project, StringComparison.OrdinalIgnoreCase) ||
                !Match(started.RootElement, "status", "live") ||
                !MeetingTranscriptProtocol.MatchesMode(room, started.RootElement))
                throw new InvalidOperationException("Invalid live session response.");

            if (!await AuthorizedAsync(room, ct))
            {
                await FailClaimAsync(room, session, operationId, "Live analysis permission changed.", false, ct);
                return;
            }
            var evidenceScope = await access.EvidenceAsync(room, ct);
            await MeetingOperationProtocol.AdvanceAsync(db, room, session, operationId, ct);
            using var result = await SendAsync(HttpMethod.Post, path + "/assist",
                room.UseIncrementalAiTranscript
                    ? (object)new { companyId = room.CompanyId, allowedProjects = allowed, evidenceScope,
                        transcriptRef = MeetingTranscriptProtocol.Reference(room, room.AiAnalyzedSequence, through),
                        dismiss = Array.Empty<string>() }
                    : new { companyId = room.CompanyId, allowedProjects = allowed, evidenceScope, transcript = text.ToString(),
                        dismiss = Array.Empty<string>() },
                ct, MeetingOperationProtocol.Key(operationId, "apply"));
            var root = result.RootElement;
            MeetingResultValidator.LiveSuggestions(root, through);
            // No trailing newline: the existing agent counts the last line
            // as provisional. It will see it again when a new segment arrives.
            if (!MeetingTranscriptProtocol.AcknowledgesAnalysis(room, root, through) ||
                !root.TryGetProperty("suggestions", out var suggestions) || suggestions.ValueKind != JsonValueKind.Array)
                throw new InvalidOperationException("Invalid live analysis acknowledgement.");

            await db.MeetingRooms.IgnoreQueryFilters()
                .Where(x => x.CompanyId == room.CompanyId && x.Id == room.Id &&
                    x.AiSessionId == session && x.AiAnalysisInFlight && x.AiOperationId == operationId && x.AiAnalyzedSequence == room.AiAnalyzedSequence)
                .ExecuteUpdateAsync(u => u.SetProperty(x => x.AiAnalyzedSequence, through)
                    .SetProperty(x => x.AiAnalysisInFlight, false)
                    .SetProperty(x => x.AiOperationId, (Guid?)null)
                    .SetProperty(x => x.AiOperationKind, (string?)null)
                    .SetProperty(x => x.AiOperationStage, (string?)null)
                    .SetProperty(x => x.AiOperationThroughSequence, (long?)null)
                    .SetProperty(x => x.AiOperationCheckedAtUtc, (DateTime?)null)
                    .SetProperty(x => x.AiAnalysisError, (string?)null), ct);
        }
        catch (Exception) when (!ct.IsCancellationRequested)
        {
            // Timeout may mean AI is still running. Do not send a competing
            // request until the attempt is explicitly reconciled.
            await FailClaimAsync(room, session, operationId, "Live analysis needs reconciliation.", uncertain, ct);
        }
        // On process shutdown the durable in-flight marker intentionally
        // remains; a restart cannot overlap an unconfirmed AI request.
    }

    private async Task<bool> AuthorizedAsync(MeetingRoom room, CancellationToken ct)
    {
        var grants = await permissions.LoadAsync(room.CompanyId, room.HostEmployeeId, ct);
        return grants is not null && grants.Allows(MeetingPermission.ManageLiveSessions) &&
            grants.Allows(MeetingPermission.UseAgent) && grants.Allows(MeetingPermission.ReadApproved) &&
            await projects.ReadProjectAsync(room.CompanyId, room.HostEmployeeId, room.ProjectId, ct) is not null;
    }

    private Task<int> FailUnclaimedAsync(MeetingRoom room, string reason, CancellationToken ct) =>
        db.MeetingRooms.IgnoreQueryFilters().Where(x => x.Id == room.Id && x.CompanyId == room.CompanyId &&
            x.Status == MeetingRoomStatus.Active && !x.AiAnalysisInFlight && x.AiAnalyzedSequence == room.AiAnalyzedSequence)
            .ExecuteUpdateAsync(u => u.SetProperty(x => x.AiAnalysisError, reason)
                .SetProperty(x => x.ProcessingStatus, MeetingProcessingStatus.Failed), ct);

    private Task<int> FailClaimAsync(MeetingRoom room, string session, Guid? operationId, string reason, bool uncertain, CancellationToken ct) =>
        db.MeetingRooms.IgnoreQueryFilters().Where(x => x.Id == room.Id && x.CompanyId == room.CompanyId &&
            x.AiSessionId == session && x.AiAnalysisInFlight && x.AiOperationId == operationId)
            .ExecuteUpdateAsync(u => u.SetProperty(x => x.AiAnalysisInFlight, uncertain)
                .SetProperty(x => x.AiOperationId, x => uncertain ? x.AiOperationId : null)
                .SetProperty(x => x.AiOperationKind, x => uncertain ? x.AiOperationKind : null)
                .SetProperty(x => x.AiOperationStage, x => uncertain ? x.AiOperationStage : null)
                .SetProperty(x => x.AiOperationThroughSequence, x => uncertain ? x.AiOperationThroughSequence : null)
                .SetProperty(x => x.AiAnalysisError, reason)
                .SetProperty(x => x.ProcessingStatus, MeetingProcessingStatus.Failed), ct);

    private async Task<JsonDocument> SendAsync(HttpMethod method, string path, object payload, CancellationToken ct, string? operationKey = null)
    {
        var cfg = options.Value;
        using var client = clients.CreateClient("SynTrace.LiveRoomAnalysis");
        client.Timeout = Timeout.InfiniteTimeSpan;
        client.MaxResponseContentBufferSize = 4 * 1024 * 1024;
        using var request = new HttpRequestMessage(method, cfg.BaseUrl.TrimEnd('/') + path)
        { Content = JsonContent.Create(payload) };
        request.Headers.Add("X-Internal-Api-Key", cfg.ApiKey);
        request.Headers.Add("X-Correlation-Id", Guid.NewGuid().ToString("N"));
        if (operationKey is not null) request.Headers.Add("X-Meeting-Operation-Id", operationKey);
        using var timeout = CancellationTokenSource.CreateLinkedTokenSource(ct);
        timeout.CancelAfter(TimeSpan.FromSeconds(Math.Clamp(cfg.TimeoutSeconds, 1, 180)));
        using var response = await client.SendAsync(request, timeout.Token);
        response.EnsureSuccessStatusCode();
        return JsonDocument.Parse(await response.Content.ReadAsByteArrayAsync(timeout.Token));
    }

    private static bool Match(JsonElement root, string key, string value, StringComparison comparison = StringComparison.Ordinal) =>
        root.ValueKind == JsonValueKind.Object && root.TryGetProperty(key, out var field) &&
        field.ValueKind == JsonValueKind.String && string.Equals(field.GetString(), value, comparison);

    private static string OneLine(string value) =>
        new string(value.Select(c => char.IsControl(c) || c is '\u2028' or '\u2029' ? ' ' : c).ToArray()).Trim();
}
