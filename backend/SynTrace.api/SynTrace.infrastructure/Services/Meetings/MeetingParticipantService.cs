using System.Data;
using Microsoft.EntityFrameworkCore;
using SynTrace.Application.Contracts;
using SynTrace.Application.Contracts.Meetings;
using SynTrace.Application.Exceptions;
using SynTrace.Domain.Entities;
using SynTrace.Domain.Enums;
using SynTrace.Infrastructure.Integrations.GitHub;
using SynTrace.Infrastructure.Persistence.Context;

namespace SynTrace.Infrastructure.Services.Meetings;

public sealed class MeetingParticipantService(SynTraceDbContext db, ICurrentTenant tenant, ICurrentEmployee employee,
    IMeetingPermissionService permissions, ProjectIntegrationAccess projects, ILiveKitRoomClient media)
    : IMeetingParticipantService
{
    public async Task<MeetingRoomCapabilities> GetCapabilitiesAsync(Guid id, CancellationToken ct)
    {
        await using var tx = await db.Database.BeginTransactionAsync(IsolationLevel.Serializable, ct);
        var (room, grants) = await ResolveRoomAsync(id, ct);
        var host = room.HostEmployeeId == employee.EmployeeId;
        var active = room.Status == MeetingRoomStatus.Active;
        var manage = host && grants.Contains(MeetingPermission.ManageLiveSessions);
        var removed = await db.MeetingParticipants.AnyAsync(x => x.CompanyId == room.CompanyId &&
            x.MeetingRoomId == id && x.EmployeeId == employee.EmployeeId && x.RemovedAtUtc != null, ct);
        var copilot = manage && MeetingOperationPolicy.CanUseLiveAgent(grants) && !removed;
        var result = new MeetingRoomCapabilities(host, active && !removed,
            manage && active, manage && (active || room.Status == MeetingRoomStatus.Created),
            active && copilot, copilot);
        await tx.CommitAsync(ct);
        return result;
    }

    public async Task<MeetingParticipantPage> ListAsync(Guid id, int page, int pageSize, CancellationToken ct)
    {
        if (page is < 1 or > 10000 || pageSize is < 1 or > 100)
            throw new RequestFailureException(400, "Invalid participant pagination.");
        await using var tx = await db.Database.BeginTransactionAsync(IsolationLevel.Serializable, ct);
        var room = await RequireHostAsync(id, ct);
        var query = db.MeetingParticipants.AsNoTracking().Where(x => x.CompanyId == room.CompanyId &&
            x.MeetingRoomId == id && x.Kind != MeetingParticipantKind.TranscriptionWorker);
        var count = await query.CountAsync(ct);
        var rows = await query.OrderBy(x => x.CreatedAtUtc).ThenBy(x => x.Id)
            .Skip((page - 1) * pageSize).Take(pageSize).ToListAsync(ct);
        var result = new MeetingParticipantPage(rows.Select(x => new MeetingParticipantResponse(
            x.Id, x.MediaIdentity, x.DisplayName, x.Kind.ToString(), x.EmployeeId == room.HostEmployeeId,
            x.FirstJoinedAtUtc, x.LastLeftAtUtc, x.RemovedAtUtc)).ToArray(), page, pageSize, count);
        await tx.CommitAsync(ct);
        return result;
    }

    public async Task RemoveAsync(Guid id, Guid participantId, CancellationToken ct)
    {
        string roomName;
        string? roomSid;
        string companyId;
        string identity;
        await using (var tx = await db.Database.BeginTransactionAsync(IsolationLevel.Serializable, ct))
        {
            var room = await RequireHostAsync(id, ct);
            if (room.Status != MeetingRoomStatus.Active)
                throw new RequestFailureException(409, "The meeting is not active.");
            var participant = await db.MeetingParticipants.SingleOrDefaultAsync(x =>
                x.CompanyId == room.CompanyId && x.MeetingRoomId == id && x.Id == participantId, ct)
                ?? throw new RequestFailureException(404, "Meeting participant was not found.");
            if (participant.EmployeeId == room.HostEmployeeId ||
                participant.Kind == MeetingParticipantKind.TranscriptionWorker)
                throw new RequestFailureException(403, "This participant cannot be removed.");
            // Persist the admission barrier before the remote call. A retry
            // still attempts provider disconnection if the first call failed.
            participant.RemovedAtUtc ??= DateTime.UtcNow;
            MeetingConsent.Apply(participant, false);
            // An anonymous person could create a fresh session using the same
            // shared link. Revoke the entire invitation, not just their session.
            if (participant.Kind == MeetingParticipantKind.Guest && participant.InvitationId is Guid invitationId)
            {
                var invite = await db.MeetingInvitations.SingleOrDefaultAsync(x =>
                    x.CompanyId == room.CompanyId && x.MeetingRoomId == id && x.Id == invitationId, ct);
                if (invite is not null)
                {
                    invite.RevokedAtUtc ??= DateTime.UtcNow;
                    var guests = await db.MeetingParticipants.Where(x => x.CompanyId == room.CompanyId &&
                        x.MeetingRoomId == id && x.InvitationId == invitationId && x.Kind == MeetingParticipantKind.Guest &&
                        x.RemovedAtUtc == null).ToListAsync(ct);
                    foreach (var guest in guests)
                    {
                        guest.RemovedAtUtc = DateTime.UtcNow;
                        MeetingConsent.Apply(guest, false);
                    }
                }
            }
            roomName = room.MediaRoomName;
            roomSid = room.MediaRoomSid;
            companyId = room.CompanyId;
            identity = participant.MediaIdentity;
            await db.SaveChangesAsync(ct);
            await tx.CommitAsync(ct);
        }
        var remote = await media.FindAsync(roomName, ct);
        if (remote is null || !string.Equals(remote.Sid, roomSid, StringComparison.Ordinal)) return;
        await media.RemoveParticipantAsync(roomName, identity, ct);
        await db.MeetingParticipants.Where(x => x.CompanyId == companyId && x.MeetingRoomId == id &&
            x.Id == participantId && x.RemovedAtUtc != null)
            .ExecuteUpdateAsync(u => u.SetProperty(x => x.MediaRevocationConfirmedAtUtc, DateTime.UtcNow), ct);
    }

    public async Task<MeetingConsentResponse> UpdateOwnConsentAsync(Guid id, UpdateMeetingConsentRequest request, CancellationToken ct)
    {
        if (request.TranscriptionConsent is not bool consent)
            throw new RequestFailureException(400, "An explicit transcription choice is required.");
        await using var tx = await db.Database.BeginTransactionAsync(IsolationLevel.Serializable, ct);
        // Withdrawal remains available to the actual participant if their
        // feature grants were removed mid-call. Opt-in requires current grants.
        var room = consent ? (await ResolveRoomAsync(id, ct)).Room :
            await db.MeetingRooms.AsNoTracking().SingleOrDefaultAsync(x =>
                x.CompanyId == tenant.CompanyId && x.Id == id, ct)
                ?? throw new RequestFailureException(404, "Meeting room was not found.");
        var canWithdraw = !consent && room.CaptureSealedAtUtc == null &&
            room.Status is (MeetingRoomStatus.Ending or MeetingRoomStatus.Ended);
        if (room.Status != MeetingRoomStatus.Active && !canWithdraw)
            throw new RequestFailureException(409, "Meeting capture is not active.");
        var participant = await db.MeetingParticipants.SingleOrDefaultAsync(x =>
            x.CompanyId == room.CompanyId && x.MeetingRoomId == id &&
            x.Kind == MeetingParticipantKind.Employee && x.EmployeeId == employee.EmployeeId, ct)
            ?? throw new RequestFailureException(404, "Meeting participant was not found.");
        if (consent && participant.RemovedAtUtc is not null)
            throw new RequestFailureException(403, "Meeting participant was removed.");
        var result = MeetingConsent.Apply(participant, consent);
        await db.SaveChangesAsync(ct);
        await tx.CommitAsync(ct);
        return result;
    }

    private async Task<MeetingRoom> RequireHostAsync(Guid id, CancellationToken ct)
    {
        var (room, grants) = await ResolveRoomAsync(id, ct);
        if (room.HostEmployeeId != employee.EmployeeId || !grants.Contains(MeetingPermission.ManageLiveSessions))
            throw new RequestFailureException(403, "Only the authorized host can manage participants.");
        return room;
    }

    private async Task<(MeetingRoom Room, IReadOnlySet<string> Grants)> ResolveRoomAsync(Guid id, CancellationToken ct)
    {
        var grants = await permissions.GetForEmployeeAsync(tenant.CompanyId, employee.EmployeeId, ct);
        if (!grants.Contains(MeetingPermission.ReadPending) && !grants.Contains(MeetingPermission.ManageLiveSessions))
            throw new RequestFailureException(403, "Live meeting read permission is required.");
        var room = await db.MeetingRooms.AsNoTracking().SingleOrDefaultAsync(x =>
            x.CompanyId == tenant.CompanyId && x.Id == id, ct)
            ?? throw new RequestFailureException(404, "Meeting room was not found.");
        if (await projects.ReadProjectAsync(tenant.CompanyId, employee.EmployeeId, room.ProjectId, ct) is null)
            throw new RequestFailureException(404, "Project was not found.");
        return (room, grants);
    }
}
