using System.Data;
using Microsoft.EntityFrameworkCore;
using SynTrace.Application.Contracts.Meetings;
using SynTrace.Application.Exceptions;
using SynTrace.Domain.Enums;
using SynTrace.Infrastructure.Persistence.Context;
using SynTrace.Infrastructure.Services.Authorization;

namespace SynTrace.Infrastructure.Services.Meetings;

// Read only the immutable range assigned to the current AI operation.
// The internal service key is checked by the controller before invocation.
public sealed class MeetingAnalysisTranscriptReader(SynTraceDbContext db, LiveRoomCopilotAccess access,
    EmployeePermissionReader permissions)
{
    public async Task<MeetingAnalysisTranscriptPage> ReadAsync(Guid id, string sessionId, string operationId,
        long after, int take, CancellationToken ct)
    {
        if (id == Guid.Empty || after < 0 || take is < 1 or > 16 ||
            sessionId is not { Length: 37 } || !sessionId.StartsWith("room-", StringComparison.Ordinal) ||
            !Guid.TryParseExact(sessionId[5..], "N", out _) ||
            operationId is not { Length: 38 } || !operationId.EndsWith("-apply", StringComparison.Ordinal) ||
            !Guid.TryParseExact(operationId[..32], "N", out var operation))
            throw new RequestFailureException(400, "Invalid transcript read request.");
        await using var tx = await db.Database.BeginTransactionAsync(IsolationLevel.Serializable, ct);
        var room = await db.MeetingRooms.IgnoreQueryFilters().AsNoTracking()
            .SingleOrDefaultAsync(x => x.Id == id && x.AiSessionId == sessionId &&
                x.AiOperationId == operation && x.AiAnalysisInFlight &&
                x.AiOperationStage == "apply" && x.UseIncrementalAiTranscript, ct);
        if (room is null || !string.Equals(room.AiSessionId, sessionId, StringComparison.Ordinal) ||
            !string.Equals(MeetingOperationProtocol.Key(operation, "apply"), operationId, StringComparison.Ordinal) ||
            room.AiOperationThroughSequence is not long through || through < 0 || through >= room.NextTranscriptSequence)
            throw new RequestFailureException(404, "Transcript operation is unavailable.");
        if (await access.ResolveAsync(room.CompanyId, room.HostEmployeeId, id, ct) is null)
            throw new RequestFailureException(403, "Transcript operation is not authorized.");

        var final = room.AiOperationKind == "end";
        if (final)
        {
            if (room.Status != MeetingRoomStatus.Ended || room.CaptureSealedAtUtc is null ||
                through != room.NextTranscriptSequence - 1)
                throw new RequestFailureException(409, "Final transcript is not sealed.");
            var grants = await permissions.LoadAsync(room.CompanyId, room.HostEmployeeId, ct);
            if (through > 0 && (grants is null || !grants.Allows(MeetingPermission.Create) || !grants.Allows(MeetingPermission.ReadPending)))
                throw new RequestFailureException(403, "Final transcript is not authorized.");
        }
        else if (room.AiOperationKind is not ("automatic" or "ask" or "dismiss" or "wrap-up"))
            throw new RequestFailureException(409, "Invalid transcript operation.");
        // In-flight analysis may finish after media ends, but no new live
        // operation is admitted by the room service after the ending barrier.
        var lower = room.AiOperationKind == "automatic" ? room.AiAnalyzedSequence : 0;
        if (after < lower || after > through)
            throw new RequestFailureException(400, "Cursor outside the assigned transcript range.");
        var rows = await (from s in db.MeetingTranscriptSegments.IgnoreQueryFilters().AsNoTracking()
                          join p in db.MeetingParticipants.IgnoreQueryFilters().AsNoTracking() on s.ParticipantId equals p.Id
                          where s.CompanyId == room.CompanyId && s.MeetingRoomId == id &&
                              p.CompanyId == room.CompanyId && p.MeetingRoomId == id &&
                              s.SequenceNumber > after && s.SequenceNumber <= through
                          orderby s.SequenceNumber
                          select new MeetingAnalysisSegment(s.Id, s.SequenceNumber, s.ParticipantId, p.DisplayName,
                              s.StartOffsetMs, s.EndOffsetMs, s.Text, s.Language)).Take(take).ToListAsync(ct);
        var next = after;
        foreach (var row in rows)
            if (row.SequenceNumber != ++next)
                throw new RequestFailureException(409, "Transcript sequence gap.");
        if (next < through && rows.Count < take)
            throw new RequestFailureException(409, "Transcript sequence is incomplete.");
        await tx.CommitAsync(ct);
        return new(id, sessionId, operationId, lower, through, next, next < through, rows);
    }
}
