using System.Data;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.Options;
using SynTrace.Infrastructure.Options;
using SynTrace.Application.Contracts;
using SynTrace.Application.Contracts.Meetings;
using SynTrace.Application.Exceptions;
using SynTrace.Domain.Entities;
using SynTrace.Domain.Enums;
using SynTrace.Infrastructure.Integrations.GitHub;
using SynTrace.Infrastructure.Persistence.Context;

namespace SynTrace.Infrastructure.Services.Meetings;

public sealed class MeetingRoomService(
    SynTraceDbContext db,
    ICurrentTenant tenant,
    ICurrentEmployee employee,
    IMeetingPermissionService permissions,
    ProjectIntegrationAccess projects,
    ILiveKitRoomClient media,
    ILiveKitTokenIssuer tokens,
    IOptions<AiServiceOptions> aiOptions) : IMeetingRoomService
{
    public async Task<MeetingRoomResponse> CreateAsync(CreateMeetingRoomRequest request, CancellationToken ct)
    {
        var projectId = ValidateProjectId(request.ProjectId);
        var title = request.Title?.Trim();
        if (string.IsNullOrWhiteSpace(title) || title.Length > 200 || title.Any(char.IsControl)
            || request.RequestId == Guid.Empty)
            throw new RequestFailureException(400, "Invalid meeting title or request ID.");

        await using var tx = await db.Database.BeginTransactionAsync(IsolationLevel.Serializable, ct);
        var grants = await GetGrantsAsync(ct);
        if (!MeetingOperationPolicy.CanCreate(grants) || !grants.Contains(MeetingPermission.ManageLiveSessions))
            throw new RequestFailureException(403, "Meeting creation permission is required.");
        await RequireProjectAsync(projectId, ct);

        var id = request.RequestId ?? Guid.NewGuid();
        // A supplied request ID is an idempotency key scoped to the authenticated
        // host and project. Never let a caller overwrite an existing room.
        var existing = await db.MeetingRooms.IgnoreQueryFilters().SingleOrDefaultAsync(x => x.Id == id, ct);
        if (existing is not null)
        {
            if (existing.CompanyId != tenant.CompanyId || existing.HostEmployeeId != employee.EmployeeId ||
                existing.ProjectId != projectId || existing.Title != title)
                throw new RequestFailureException(409, "Meeting request ID cannot be reused.");
            await tx.CommitAsync(ct);
            return Map(existing);
        }

        var room = new MeetingRoom
        {
            Id = id,
            CompanyId = tenant.CompanyId,
            ProjectId = projectId,
            HostEmployeeId = employee.EmployeeId,
            Title = title,
            UseIncrementalAiTranscript = aiOptions.Value.EnableMeetingContract &&
                aiOptions.Value.EnableMeetingOperationRecovery && aiOptions.Value.EnableIncrementalMeetingTranscript,
            MediaRoomName = $"syntrace-{Guid.NewGuid():N}"
        };
        db.MeetingRooms.Add(room);
        await db.SaveChangesAsync(ct);
        await tx.CommitAsync(ct);
        return Map(room);
    }

    public async Task<MeetingRoomResponse> GetAsync(Guid id, CancellationToken ct)
    {
        await using var tx = await db.Database.BeginTransactionAsync(IsolationLevel.Serializable, ct);
        await RequireReadAsync(ct);
        var room = await ReadRoomAsync(id, ct);
        await RequireProjectAsync(room.ProjectId, ct);
        await tx.CommitAsync(ct);
        return Map(room);
    }

    public async Task<MeetingRoomPage> ListAsync(string projectId, int page, int pageSize, CancellationToken ct)
    {
        projectId = ValidateProjectId(projectId);
        if (page is < 1 or > 10000 || pageSize is < 1 or > 100)
            throw new RequestFailureException(400, "Invalid meeting pagination.");

        await using var tx = await db.Database.BeginTransactionAsync(IsolationLevel.Serializable, ct);
        await RequireReadAsync(ct);
        await RequireProjectAsync(projectId, ct);
        var query = db.MeetingRooms.AsNoTracking().Where(x =>
            x.CompanyId == tenant.CompanyId && x.ProjectId == projectId);
        var count = await query.CountAsync(ct);
        var rooms = await query.OrderByDescending(x => x.CreatedAtUtc).ThenByDescending(x => x.Id)
            .Skip((page - 1) * pageSize).Take(pageSize).ToListAsync(ct);
        await tx.CommitAsync(ct);
        return new(rooms.Select(Map).ToArray(), page, pageSize, count);
    }

    public async Task<MeetingRoomResponse> StartAsync(Guid id, CancellationToken ct)
    {
        await using var tx = await db.Database.BeginTransactionAsync(IsolationLevel.Serializable, ct);
        var grants = await GetGrantsAsync(ct);
        if (!grants.Contains(MeetingPermission.ManageLiveSessions) || !MeetingOperationPolicy.CanCreate(grants))
            throw new RequestFailureException(403, "Meeting start permission is required.");

        var room = await ReadRoomAsync(id, ct, tracking: true);
        await RequireProjectAsync(room.ProjectId, ct);
        if (room.HostEmployeeId != employee.EmployeeId)
            throw new RequestFailureException(403, "Only the meeting host can start this meeting.");

        if (room.Status == MeetingRoomStatus.Active)
        {
            await tx.CommitAsync(ct);
            return Map(room);
        }
        if (room.Status != MeetingRoomStatus.Created)
            throw new RequestFailureException(409, "This meeting cannot be started.");

        // Acquire the write lock before calling the provider. A failure rolls
        // the transaction back to Created. The stable server-generated name
        // makes a retry safe if LiveKit created the room before a timeout.
        room.Status = MeetingRoomStatus.Starting;
        try
        {
            await db.SaveChangesAsync(ct);
            var created = await media.CreateAsync(room.MediaRoomName, ct);
            room.MediaRoomSid = created.Sid;
            room.Status = MeetingRoomStatus.Active;
            room.StartedAtUtc = DateTime.UtcNow;
            await db.SaveChangesAsync(ct);
            await tx.CommitAsync(ct);
        }
        catch (DbUpdateConcurrencyException)
        {
            throw new RequestFailureException(409, "Meeting state changed. Reload and retry.");
        }

        return Map(room);
    }

    public async Task<JoinMeetingRoomResponse> JoinAsync(Guid id, JoinMeetingRoomRequest request, CancellationToken ct)
    {
        await using var tx = await db.Database.BeginTransactionAsync(IsolationLevel.Serializable, ct);
        await RequireReadAsync(ct);
        var room = await ReadRoomAsync(id, ct);
        await RequireProjectAsync(room.ProjectId, ct);

        if (room.Status != MeetingRoomStatus.Active || string.IsNullOrWhiteSpace(room.MediaRoomSid))
            throw new RequestFailureException(409, "The meeting is not active.");

        var actor = await db.Employees.AsNoTracking().SingleOrDefaultAsync(x =>
            x.CompanyId == tenant.CompanyId && x.Id == employee.EmployeeId, ct)
            ?? throw new RequestFailureException(403, "Employee is not available.");

        var participant = await db.MeetingParticipants.SingleOrDefaultAsync(x =>
            x.CompanyId == tenant.CompanyId && x.MeetingRoomId == room.Id &&
            x.Kind == MeetingParticipantKind.Employee && x.EmployeeId == actor.Id, ct);

        if (participant?.RemovedAtUtc is not null)
            throw new RequestFailureException(403, "Meeting participant was removed.");

        if (request.TranscriptionConsent is null &&
            (participant is null || (participant.TranscriptionConsentAtUtc is null &&
                participant.TranscriptionConsentWithdrawnAtUtc is null)))
            throw new RequestFailureException(400, "Choose whether to consent to transcription before joining.");

        // Never recreate a closed or replaced provider room from a join request.
        // Disable automatic room creation in the LiveKit Cloud project as well.
        var remote = await media.FindAsync(room.MediaRoomName, ct);
        if (remote is null || !string.Equals(remote.Sid, room.MediaRoomSid, StringComparison.Ordinal))
            throw new RequestFailureException(409, "The media room is no longer available.");

        if (participant is null)
        {
            var name = string.Join(" ", new[] { actor.FirstName, actor.LastName }
                .Where(x => !string.IsNullOrWhiteSpace(x))).Trim();
            name = new string(name.Where(c => !char.IsControl(c)).Take(200).ToArray()).Trim();
            var participantId = Guid.NewGuid();
            participant = new MeetingParticipant
            {
                Id = participantId,
                CompanyId = tenant.CompanyId,
                MeetingRoomId = room.Id,
                Kind = MeetingParticipantKind.Employee,
                EmployeeId = actor.Id,
                MediaIdentity = $"employee-{participantId:N}",
                DisplayName = string.IsNullOrWhiteSpace(name) ? "Employee" : name
            };
            db.MeetingParticipants.Add(participant);
        }

        var now = DateTime.UtcNow;
        var hasConsent = participant.TranscriptionConsentAtUtc is not null &&
            participant.TranscriptionConsentWithdrawnAtUtc is null;

        if (request.TranscriptionConsent == true && !hasConsent)
        {
            participant.TranscriptionConsentAtUtc = now;
            participant.TranscriptionConsentWithdrawnAtUtc = null;
        }
        else if (request.TranscriptionConsent == false &&
            participant.TranscriptionConsentWithdrawnAtUtc is null)
        {
            participant.TranscriptionConsentWithdrawnAtUtc = now;
        }

        // Issuance is not proof of actual media connection. FirstJoinedAtUtc
        // and LastLeftAtUtc are populated by the verified provider lifecycle.
        var connection = tokens.IssueParticipant(room.MediaRoomName,
            participant.MediaIdentity, participant.DisplayName);

        try
        {
            await db.SaveChangesAsync(ct);
            await tx.CommitAsync(ct);
        }
        catch (DbUpdateConcurrencyException)
        {
            throw new RequestFailureException(409, "Participant changed. Reload and retry.");
        }

        return new JoinMeetingRoomResponse(room.Id, participant.Id, participant.MediaIdentity,
            participant.DisplayName, room.HostEmployeeId == actor.Id,
            participant.TranscriptionConsentAtUtc is not null && participant.TranscriptionConsentWithdrawnAtUtc is null,
            connection.ServerUrl, connection.ParticipantToken, connection.ExpiresAt);
    }

    public async Task LeaveAsync(Guid id, CancellationToken ct)
    {
        await using var tx = await db.Database.BeginTransactionAsync(IsolationLevel.Serializable, ct);
        // Current authenticated employee may always leave their own participation,
        // even if their meeting or project grants were revoked during the call.
        var room = await ReadRoomAsync(id, ct);
        var participant = await db.MeetingParticipants.SingleOrDefaultAsync(x =>
            x.CompanyId == tenant.CompanyId && x.MeetingRoomId == id &&
            x.Kind == MeetingParticipantKind.Employee && x.EmployeeId == employee.EmployeeId, ct)
            ?? throw new RequestFailureException(404, "Meeting participant was not found.");

        if (room.Status == MeetingRoomStatus.Active)
        {
            await media.RemoveParticipantAsync(room.MediaRoomName, participant.MediaIdentity, ct);
            // Voluntary departure is not a moderation ban. Rejoining still
            // requires all current permissions and a new scoped token.
            if (participant.FirstJoinedAtUtc is not null)
                participant.LastLeftAtUtc = DateTime.UtcNow;
            await db.SaveChangesAsync(ct);
        }
        await tx.CommitAsync(ct);
    }

    public async Task<MeetingRoomResponse> EndAsync(Guid id, CancellationToken ct)
    {
        string roomName;
        string? roomSid;
        // Commit the admission barrier first. Never roll back to Active after
        // an ambiguous remote deletion. Ending is an explicitly retryable state.
        await using (var tx = await db.Database.BeginTransactionAsync(IsolationLevel.Serializable, ct))
        {
            var grants = await GetGrantsAsync(ct);
            if (!grants.Contains(MeetingPermission.ManageLiveSessions))
                throw new RequestFailureException(403, "Meeting management permission is required.");

            var room = await ReadRoomAsync(id, ct, tracking: true);
            await RequireProjectAsync(room.ProjectId, ct);
            if (room.HostEmployeeId != employee.EmployeeId)
                throw new RequestFailureException(403, "Only the meeting host can end this meeting.");

            if (room.Status == MeetingRoomStatus.Ended)
            {
                await tx.CommitAsync(ct);
                return Map(room);
            }
            if (room.Status != MeetingRoomStatus.Active && room.Status != MeetingRoomStatus.Ending)
                throw new RequestFailureException(409, "This meeting cannot be ended.");

            roomName = room.MediaRoomName;
            roomSid = room.MediaRoomSid;
            if (room.Status == MeetingRoomStatus.Active)
            {
                room.Status = MeetingRoomStatus.Ending;
                // Ending itself blocks admission. Keep unrevoked guest consent
                // valid for already captured speech until the transcript is sealed.
                room.CaptureStopAtUtc ??= DateTime.UtcNow;

                await db.SaveChangesAsync(ct);
            }

            await tx.CommitAsync(ct);
        }

        // No SQL transaction is held during remote deletion. DeleteRoom
        // disconnects all media participants; a missing room is also closed.
        var remote = await media.FindAsync(roomName, ct);
        if (remote is not null && string.Equals(remote.Sid, roomSid, StringComparison.Ordinal))
            await media.DeleteAsync(roomName, ct);

        // Re-read because webhook/retry processing may have completed the
        // state transition while the provider request was in flight.
        db.ChangeTracker.Clear();
        await using var finalize = await db.Database.BeginTransactionAsync(IsolationLevel.Serializable, ct);
        var current = await ReadRoomAsync(id, ct, tracking: true);
        if (current.Status == MeetingRoomStatus.Ended)
        {
            await finalize.CommitAsync(ct);
            return Map(current);
        }
        if (current.Status != MeetingRoomStatus.Ending)
            throw new RequestFailureException(409, "Meeting state changed. Reload and retry.");

        current.Status = MeetingRoomStatus.Ended;
        current.EndedAtUtc = DateTime.UtcNow;
        current.CaptureStopAtUtc ??= current.EndedAtUtc;
        // Do not mark AI processing complete when only the media has ended.
        // Final transcript/analysis orchestration is handled separately.
        if (current.ProcessingStatus is MeetingProcessingStatus.Running or MeetingProcessingStatus.NotStarted)
            current.ProcessingStatus = MeetingProcessingStatus.Finalizing;

        await db.SaveChangesAsync(ct);
        await finalize.CommitAsync(ct);
        return Map(current);
    }

    public async Task<MeetingRoomResponse> CancelAsync(Guid id, CancellationToken ct)
    {
        await using var tx = await db.Database.BeginTransactionAsync(IsolationLevel.Serializable, ct);
        var grants = await GetGrantsAsync(ct);
        if (!grants.Contains(MeetingPermission.ManageLiveSessions))
            throw new RequestFailureException(403, "Meeting management permission is required.");
        var room = await ReadRoomAsync(id, ct, tracking: true);
        await RequireProjectAsync(room.ProjectId, ct);
        if (room.HostEmployeeId != employee.EmployeeId)
            throw new RequestFailureException(403, "Only the meeting host can cancel this meeting.");
        if (room.Status == MeetingRoomStatus.Cancelled)
        {
            await tx.CommitAsync(ct);
            return Map(room);
        }
        if (room.Status != MeetingRoomStatus.Created)
            throw new RequestFailureException(409, "Only a meeting that has not started can be cancelled.");

        var invites = await db.MeetingInvitations.Where(x =>
            x.CompanyId == tenant.CompanyId && x.MeetingRoomId == id && x.RevokedAtUtc == null).ToListAsync(ct);
        foreach (var invite in invites) invite.RevokedAtUtc = DateTime.UtcNow;

        room.Status = MeetingRoomStatus.Cancelled;
        room.EndedAtUtc = DateTime.UtcNow;
        await db.SaveChangesAsync(ct);
        await tx.CommitAsync(ct);
        return Map(room);
    }

    private Task<IReadOnlySet<string>> GetGrantsAsync(CancellationToken ct) =>
        permissions.GetForEmployeeAsync(tenant.CompanyId, employee.EmployeeId, ct);

    private async Task RequireReadAsync(CancellationToken ct)
    {
        var grants = await GetGrantsAsync(ct);
        if (!grants.Contains(MeetingPermission.ReadPending) &&
            !grants.Contains(MeetingPermission.ManageLiveSessions))
            throw new RequestFailureException(403, "Live meeting read permission is required.");
    }

    private async Task RequireProjectAsync(string id, CancellationToken ct)
    {
        if (await projects.ReadProjectAsync(tenant.CompanyId, employee.EmployeeId, id, ct) is null)
            throw new RequestFailureException(404, "Project was not found.");
    }

    private async Task<MeetingRoom> ReadRoomAsync(Guid id, CancellationToken ct, bool tracking = false)
    {
        var query = tracking ? db.MeetingRooms.AsQueryable() : db.MeetingRooms.AsNoTracking();
        return await query.SingleOrDefaultAsync(x => x.CompanyId == tenant.CompanyId && x.Id == id, ct)
            ?? throw new RequestFailureException(404, "Meeting room was not found.");
    }

    private MeetingRoomResponse Map(MeetingRoom room) => new(
        room.Id, room.ProjectId, room.Title, room.HostEmployeeId,
        room.HostEmployeeId == employee.EmployeeId, room.Status.ToString(),
        room.ProcessingStatus.ToString(), room.CreatedAtUtc, room.StartedAtUtc, room.EndedAtUtc);

    private static string ValidateProjectId(string? value)
    {
        if (string.IsNullOrWhiteSpace(value) || value.Length > 450 || value.Any(char.IsControl))
            throw new RequestFailureException(400, "A valid SynTrace project ID is required.");
        return value.Trim();
    }
}
