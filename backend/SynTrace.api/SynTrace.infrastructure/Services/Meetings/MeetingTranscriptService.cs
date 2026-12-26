using System.Data;
using Microsoft.EntityFrameworkCore;
using SynTrace.Application.Contracts;
using SynTrace.Application.Contracts.Meetings;
using SynTrace.Application.Exceptions;
using SynTrace.Domain.Entities;
using SynTrace.Domain.Enums;
using SynTrace.Infrastructure.Integrations.GitHub;
using SynTrace.Infrastructure.Persistence.Context;
using SynTrace.Infrastructure.Services.Authorization;

namespace SynTrace.Infrastructure.Services.Meetings;

public sealed class MeetingTranscriptService(SynTraceDbContext db, ICurrentTenant tenant, ICurrentEmployee employee,
    IMeetingPermissionService permissions, EmployeePermissionReader permissionReader, ProjectIntegrationAccess projects,
    ILiveKitRoomClient media, ILiveKitTokenIssuer tokens) : IMeetingTranscriptService
{
    public async Task<ActiveMeetingCapturePage> ListActiveAsync(int page, int pageSize, CancellationToken ct)
    {
        if (page is < 1 or > 10000 || pageSize is < 1 or > 100)
            throw new RequestFailureException(400, "Invalid meeting pagination.");
        var rooms = await db.MeetingRooms.IgnoreQueryFilters().AsNoTracking()
            .Where(x => x.Status == MeetingRoomStatus.Active && x.StartedAtUtc != null && x.MediaRoomSid != null)
            .OrderBy(x => x.Id).Skip((page - 1) * pageSize).Take(pageSize + 1).ToListAsync(ct);
        var items = new List<ActiveMeetingCapture>();
        foreach (var room in rooms.Take(pageSize))
            if (await HostCanUseCopilotAsync(room, ct))
                items.Add(new(room.Id, Utc(room.StartedAtUtc!.Value)));
        return new(items, page, rooms.Count > pageSize);
    }

    public async Task<MeetingCaptureConnection> ConnectWorkerAsync(Guid id, CancellationToken ct)
    {
        await using var tx = await db.Database.BeginTransactionAsync(IsolationLevel.Serializable, ct);
        var room = await RequireCaptureRoomAsync(id, false, ct);
        var remote = await media.FindAsync(room.MediaRoomName, ct);
        if (remote is null || !string.Equals(remote.Sid, room.MediaRoomSid, StringComparison.Ordinal))
            throw new RequestFailureException(409, "Media room is unavailable.");

        var identity = $"transcription-{room.Id:N}";
        var worker = await db.MeetingParticipants.IgnoreQueryFilters().SingleOrDefaultAsync(x =>
            x.CompanyId == room.CompanyId && x.MeetingRoomId == room.Id && x.MediaIdentity == identity, ct);
        if (worker is null)
        {
            worker = new MeetingParticipant
            {
                CompanyId = room.CompanyId, MeetingRoomId = room.Id,
                Kind = MeetingParticipantKind.TranscriptionWorker,
                MediaIdentity = identity, DisplayName = "Transcription"
            };
            db.MeetingParticipants.Add(worker);
        }
        if (worker.Kind != MeetingParticipantKind.TranscriptionWorker || worker.RemovedAtUtc is not null)
            throw new RequestFailureException(409, "Capture participant is unavailable.");
        var connection = tokens.IssueTranscriptionWorker(room.MediaRoomName, worker.MediaIdentity);
        await db.SaveChangesAsync(ct);
        await tx.CommitAsync(ct);
        return new(room.Id, worker.Id, worker.MediaIdentity, Utc(room.StartedAtUtc!.Value),
            connection.ServerUrl, connection.ParticipantToken, connection.ExpiresAt);
    }

    public Task<MeetingCapturePolicy> GetCapturePolicyAsync(Guid id, CancellationToken ct) =>
        PolicyAsync(id, false, ct);

    public Task<MeetingCapturePolicy> GetDrainPolicyAsync(Guid id, CancellationToken ct) =>
        PolicyAsync(id, true, ct);

    private async Task<MeetingCapturePolicy> PolicyAsync(Guid id, bool draining, CancellationToken ct)
    {
        await using var tx = await db.Database.BeginTransactionAsync(IsolationLevel.Serializable, ct);
        var room = await RequireCaptureRoomAsync(id, draining, ct);
        var cutoff = room.CaptureStopAtUtc ?? room.EndedAtUtc;
        if (draining && (room.Status == MeetingRoomStatus.Active || cutoff is null))
            throw new RequestFailureException(409, "Room is not draining.");
        var candidates = await db.MeetingParticipants.IgnoreQueryFilters().AsNoTracking()
            .Where(x => x.CompanyId == room.CompanyId && x.MeetingRoomId == id &&
                x.Kind != MeetingParticipantKind.TranscriptionWorker && x.RemovedAtUtc == null &&
                x.TranscriptionConsentAtUtc != null && x.TranscriptionConsentWithdrawnAtUtc == null).ToListAsync(ct);
        var speakers = new List<MeetingCaptureSpeaker>();
        foreach (var p in candidates)
            if (await SpeakerAllowedAsync(room, p, ct))
                speakers.Add(new(p.Id, p.MediaIdentity, Utc(p.TranscriptionConsentAtUtc!.Value)));
        var checkedAt = DateTimeOffset.UtcNow;
        await tx.CommitAsync(ct);
        return new(id, Utc(room.StartedAtUtc!.Value), checkedAt, speakers,
            draining && cutoff.HasValue ? Utc(cutoff.Value) : null);
    }

    public async Task<SubmitMeetingTranscriptResponse> SubmitAsync(Guid id, SubmitMeetingTranscriptRequest request, CancellationToken ct)
    {
        if (request.WorkerParticipantId == Guid.Empty || request.Segments is null || request.Segments.Count is < 1 or > 50)
            throw new RequestFailureException(400, "Invalid transcript batch.");
        foreach (var segment in request.Segments)
        {
            if (segment is null || !Identifier(segment.ParticipantIdentity) || !Identifier(segment.SourceSegmentId) ||
                string.IsNullOrWhiteSpace(segment.Text) || segment.Text.Length > 4000 ||
                segment.StartOffsetMs < 0 || segment.EndOffsetMs < segment.StartOffsetMs ||
                segment.EndOffsetMs > 604800000L || segment.Language?.Length > 32 ||
                segment.Language?.Any(char.IsControl) == true)
                throw new RequestFailureException(400, "Invalid transcript segment.");
        }

        await using var tx = await db.Database.BeginTransactionAsync(IsolationLevel.Serializable, ct);
        var room = await RequireCaptureRoomAsync(id, true, ct);
        // Serializable transaction, room rowversion and the unique sequence
        // index protect allocation. A competing transaction must retry.
        var workerExists = await db.MeetingParticipants.IgnoreQueryFilters().AnyAsync(x =>
            x.CompanyId == room.CompanyId && x.MeetingRoomId == id && x.Id == request.WorkerParticipantId &&
            x.Kind == MeetingParticipantKind.TranscriptionWorker && x.RemovedAtUtc == null, ct);
        if (!workerExists) throw new RequestFailureException(403, "Capture participant is unavailable.");

        var receipts = new List<TranscriptSegmentReceipt>();
        var pending = new Dictionary<(Guid, string), MeetingTranscriptSegment>();
        foreach (var segment in request.Segments)
        {
            var p = await db.MeetingParticipants.IgnoreQueryFilters().AsNoTracking().SingleOrDefaultAsync(x =>
                x.CompanyId == room.CompanyId && x.MeetingRoomId == id &&
                x.MediaIdentity == segment.ParticipantIdentity, ct);
            if (p is null || !string.Equals(p.MediaIdentity, segment.ParticipantIdentity, StringComparison.Ordinal))
            {
                receipts.Add(new(segment.ParticipantIdentity, segment.SourceSegmentId, null, "notAuthorized"));
                continue;
            }

            var key = (p.Id, segment.SourceSegmentId.ToUpperInvariant());
            if (!pending.TryGetValue(key, out var existing))
                existing = await db.MeetingTranscriptSegments.IgnoreQueryFilters().AsNoTracking().SingleOrDefaultAsync(x =>
                    x.CompanyId == room.CompanyId && x.MeetingRoomId == id && x.ParticipantId == p.Id &&
                    x.SourceSegmentId == segment.SourceSegmentId, ct);
            if (existing is not null)
            {
                var same = existing.SourceSegmentId == segment.SourceSegmentId &&
                    existing.StartOffsetMs == segment.StartOffsetMs && existing.EndOffsetMs == segment.EndOffsetMs &&
                    existing.Text == segment.Text && existing.Language == segment.Language;
                receipts.Add(new(segment.ParticipantIdentity, segment.SourceSegmentId, same ? existing.SequenceNumber : null,
                    same ? "duplicate" : "conflict"));
                continue;
            }

            var started = Utc(room.StartedAtUtc!.Value);
            var capturedFrom = started.AddMilliseconds(segment.StartOffsetMs);
            var capturedUntil = started.AddMilliseconds(segment.EndOffsetMs);
            var cutoff = room.CaptureStopAtUtc is DateTime stop ? Utc(stop)
                : room.EndedAtUtc is DateTime ended ? Utc(ended) : DateTimeOffset.UtcNow;
            if (!await SpeakerAllowedAsync(room, p, ct) ||
                p.TranscriptionConsentAtUtc is not DateTime consent ||
                Utc(consent) != segment.ConsentAtUtc || capturedFrom < Utc(consent) || capturedUntil > cutoff)
            {
                receipts.Add(new(segment.ParticipantIdentity, segment.SourceSegmentId, null, "notAuthorized"));
                continue;
            }

            var item = new MeetingTranscriptSegment
            {
                CompanyId = room.CompanyId, MeetingRoomId = id, ParticipantId = p.Id,
                SourceSegmentId = segment.SourceSegmentId, SequenceNumber = room.NextTranscriptSequence++,
                StartOffsetMs = segment.StartOffsetMs, EndOffsetMs = segment.EndOffsetMs,
                Text = segment.Text, Language = segment.Language
            };
            db.MeetingTranscriptSegments.Add(item);
            pending.Add(key, item);
            receipts.Add(new(segment.ParticipantIdentity, segment.SourceSegmentId, item.SequenceNumber, "accepted"));
        }
        await db.SaveChangesAsync(ct);
        await tx.CommitAsync(ct);
        return new(receipts);
    }

    public async Task<CompleteMeetingCaptureResponse> CompleteCaptureAsync(Guid id,
        CompleteMeetingCaptureRequest request, CancellationToken ct)
    {
        if (request.WorkerParticipantId == Guid.Empty || request.FullyFlushed is not bool fullyFlushed)
            throw new RequestFailureException(400, "A capture worker and explicit flush result are required.");
        await using var tx = await db.Database.BeginTransactionAsync(IsolationLevel.Serializable, ct);
        var room = await db.MeetingRooms.IgnoreQueryFilters().SingleOrDefaultAsync(x => x.Id == id, ct)
            ?? throw new RequestFailureException(404, "Meeting room was not found.");
        if (room.Status != MeetingRoomStatus.Ended)
            throw new RequestFailureException(409, "Wait until the media room has ended.");
        if (!await HostCanUseCopilotAsync(room, ct) ||
            !await db.MeetingParticipants.IgnoreQueryFilters().AnyAsync(x =>
                x.CompanyId == room.CompanyId && x.MeetingRoomId == id && x.Id == request.WorkerParticipantId &&
                x.Kind == MeetingParticipantKind.TranscriptionWorker && x.RemovedAtUtc == null, ct))
            throw new RequestFailureException(403, "Capture completion is not authorized.");
        if (room.CaptureSealedAtUtc is null)
            await MeetingCaptureSeal.SealAsync(db, room, !fullyFlushed, ct);
        await tx.CommitAsync(ct);
        return new(id, room.NextTranscriptSequence - 1, Utc(room.CaptureSealedAtUtc!.Value), room.CaptureIncomplete);
    }

    public async Task<MeetingTranscriptPage> ReadAsync(Guid id, long after, int take, CancellationToken ct)
    {
        if (after < 0 || take is < 1 or > 200)
            throw new RequestFailureException(400, "Invalid transcript pagination.");
        await using var tx = await db.Database.BeginTransactionAsync(IsolationLevel.Serializable, ct);
        var grants = await permissions.GetForEmployeeAsync(tenant.CompanyId, employee.EmployeeId, ct);
        var room = await db.MeetingRooms.AsNoTracking().SingleOrDefaultAsync(x =>
            x.CompanyId == tenant.CompanyId && x.Id == id, ct)
            ?? throw new RequestFailureException(404, "Meeting room was not found.");
        if (room.HostEmployeeId != employee.EmployeeId || !MeetingOperationPolicy.CanUseLiveAgent(grants) ||
            await projects.ReadProjectAsync(room.CompanyId, employee.EmployeeId, room.ProjectId, ct) is null)
            throw new RequestFailureException(403, "Private transcript access is not permitted.");
        var rows = await (from s in db.MeetingTranscriptSegments.AsNoTracking()
                          join p in db.MeetingParticipants.AsNoTracking() on s.ParticipantId equals p.Id
                          where s.CompanyId == room.CompanyId && s.MeetingRoomId == id && s.SequenceNumber > after &&
                              p.CompanyId == room.CompanyId && p.MeetingRoomId == id
                          orderby s.SequenceNumber
                          select new { Segment = s, p.DisplayName }).Take(take + 1).ToListAsync(ct);
        var items = rows.Take(take).Select(x => new MeetingTranscriptItem(x.Segment.Id, x.Segment.SequenceNumber,
            x.Segment.ParticipantId, x.DisplayName, x.Segment.StartOffsetMs, x.Segment.EndOffsetMs,
            x.Segment.Text, x.Segment.Language, Utc(x.Segment.ReceivedAtUtc))).ToArray();
        await tx.CommitAsync(ct);
        return new(items, items.Length == 0 ? after : items[^1].SequenceNumber, rows.Count > take);
    }

    private async Task<MeetingRoom> RequireCaptureRoomAsync(Guid id, bool allowDrain, CancellationToken ct)
    {
        var room = await db.MeetingRooms.IgnoreQueryFilters().SingleOrDefaultAsync(x => x.Id == id, ct)
            ?? throw new RequestFailureException(404, "Meeting room was not found.");
        var drain = allowDrain && room.CaptureSealedAtUtc == null &&
            ((room.Status == MeetingRoomStatus.Ending && room.CaptureStopAtUtc is DateTime stop &&
                stop.AddSeconds(90) >= DateTime.UtcNow) ||
             (room.Status == MeetingRoomStatus.Ended && room.EndedAtUtc is DateTime end &&
                end.AddSeconds(90) >= DateTime.UtcNow));
        if (room.CaptureSealedAtUtc is not null || room.StartedAtUtc is null ||
            string.IsNullOrWhiteSpace(room.MediaRoomSid) || (room.Status != MeetingRoomStatus.Active && !drain))
            throw new RequestFailureException(409, "Meeting capture is not active.");
        if (!await HostCanUseCopilotAsync(room, ct))
            throw new RequestFailureException(403, "Meeting capture is not authorized.");
        return room;
    }

    private async Task<bool> HostCanUseCopilotAsync(MeetingRoom room, CancellationToken ct)
    {
        var snapshot = await permissionReader.LoadAsync(room.CompanyId, room.HostEmployeeId, ct);
        return snapshot is not null && snapshot.Allows(MeetingPermission.ManageLiveSessions) &&
            snapshot.Allows(MeetingPermission.UseAgent) && snapshot.Allows(MeetingPermission.ReadApproved) &&
            await projects.ReadProjectAsync(room.CompanyId, room.HostEmployeeId, room.ProjectId, ct) is not null;
    }

    private async Task<bool> SpeakerAllowedAsync(MeetingRoom room, MeetingParticipant p, CancellationToken ct)
    {
        if (p.RemovedAtUtc is not null || p.TranscriptionConsentAtUtc is null ||
            p.TranscriptionConsentWithdrawnAtUtc is not null)
            return false;
        if (p.Kind == MeetingParticipantKind.Employee && p.EmployeeId is string employeeId)
        {
            var snapshot = await permissionReader.LoadAsync(room.CompanyId, employeeId, ct);
            return snapshot is not null && (snapshot.Allows(MeetingPermission.ReadPending) ||
                snapshot.Allows(MeetingPermission.ManageLiveSessions)) &&
                await projects.ReadProjectAsync(room.CompanyId, employeeId, room.ProjectId, ct) is not null;
        }
        if (p.Kind == MeetingParticipantKind.Guest)
            return p.GuestSessionExpiresAtUtc > DateTime.UtcNow &&
                await db.MeetingInvitations.IgnoreQueryFilters().AnyAsync(x => x.CompanyId == room.CompanyId &&
                    x.MeetingRoomId == room.Id && x.Id == p.InvitationId &&
                    x.RevokedAtUtc == null, ct);
        return false;
    }

    private static DateTimeOffset Utc(DateTime value) => new(DateTime.SpecifyKind(value, DateTimeKind.Utc));
    private static bool Identifier(string? value) => value is { Length: > 0 and <= 200 } &&
        value.All(c => char.IsAsciiLetterOrDigit(c) || c is '-' or '_' or '.' or ':');
}
