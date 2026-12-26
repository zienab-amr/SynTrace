using System.Data;
using System.Security.Cryptography;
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

public sealed class MeetingGuestService(SynTraceDbContext db, ICurrentTenant tenant, ICurrentEmployee employee,
    IMeetingPermissionService permissions, ProjectIntegrationAccess projects,
    ILiveKitRoomClient media, ILiveKitTokenIssuer tokens, EmployeePermissionReader permissionReader) : IMeetingGuestService
{
    public async Task<CreateMeetingInvitationResponse> CreateInvitationAsync(Guid id,
        CreateMeetingInvitationRequest request, CancellationToken ct)
    {
        if (request.ExpiresInMinutes is < 5 or > 1440 || request.MaxUses is < 1 or > 50)
            throw new RequestFailureException(400, "Invalid invitation expiry or usage limit.");
        await using var tx = await db.Database.BeginTransactionAsync(IsolationLevel.Serializable, ct);
        var room = await RequireHostAsync(id, ct);
        if (room.Status is not (MeetingRoomStatus.Created or MeetingRoomStatus.Active))
            throw new RequestFailureException(409, "Meeting is not accepting invitations.");

        var secret = Convert.ToHexString(RandomNumberGenerator.GetBytes(32));
        var now = DateTime.UtcNow;
        var invitation = new MeetingInvitation
        {
            CompanyId = room.CompanyId, MeetingRoomId = room.Id, CreatedByEmployeeId = employee.EmployeeId,
            TokenHash = Hash(secret), CreatedAtUtc = now, ExpiresAtUtc = now.AddMinutes(request.ExpiresInMinutes),
            MaxUses = request.MaxUses
        };
        db.MeetingInvitations.Add(invitation);
        await db.SaveChangesAsync(ct);
        await tx.CommitAsync(ct);
        return new(Map(invitation), secret);
    }

    public async Task<MeetingInvitationPage> ListInvitationsAsync(Guid id, int page, int pageSize, CancellationToken ct)
    {
        if (page is < 1 or > 10000 || pageSize is < 1 or > 100)
            throw new RequestFailureException(400, "Invalid invitation pagination.");
        await using var tx = await db.Database.BeginTransactionAsync(IsolationLevel.Serializable, ct);
        await RequireHostAsync(id, ct);
        var query = db.MeetingInvitations.AsNoTracking().Where(x =>
            x.CompanyId == tenant.CompanyId && x.MeetingRoomId == id);
        var count = await query.CountAsync(ct);
        var rows = await query.OrderByDescending(x => x.CreatedAtUtc).ThenByDescending(x => x.Id)
            .Skip((page - 1) * pageSize).Take(pageSize).ToListAsync(ct);
        await tx.CommitAsync(ct);
        return new(rows.Select(Map).ToArray(), page, pageSize, count);
    }

    public async Task<MeetingInvitationResponse> RevokeInvitationAsync(Guid id, Guid invitationId, CancellationToken ct)
    {
        await using var tx = await db.Database.BeginTransactionAsync(IsolationLevel.Serializable, ct);
        await RequireHostAsync(id, ct);
        var invite = await db.MeetingInvitations.SingleOrDefaultAsync(x =>
            x.CompanyId == tenant.CompanyId && x.MeetingRoomId == id && x.Id == invitationId, ct)
            ?? throw new RequestFailureException(404, "Invitation was not found.");
        invite.RevokedAtUtc ??= DateTime.UtcNow;
        await db.SaveChangesAsync(ct);
        await tx.CommitAsync(ct);
        return Map(invite);
    }

    public async Task<JoinMeetingRoomResponse> JoinAsync(JoinMeetingGuestRequest request, CancellationToken ct)
    {
        var sessionHash = Hash(request.GuestSessionToken);
        var invitationHash = request.InvitationToken is null ? null : Hash(request.InvitationToken);
        if (sessionHash == invitationHash)
            throw new RequestFailureException(400, "Guest session and invitation must be different.");

        await using var tx = await db.Database.BeginTransactionAsync(IsolationLevel.Serializable, ct);
        // Guest authentication has no tenant claim. The unguessable session or
        // invitation resolves its persisted tenant and exact room, never caller IDs.
        var participant = await db.MeetingParticipants.IgnoreQueryFilters().SingleOrDefaultAsync(x =>
            x.Kind == MeetingParticipantKind.Guest && x.GuestSessionTokenHash == sessionHash, ct);

        MeetingInvitation? invite;
        if (participant is not null)
        {
            invite = await db.MeetingInvitations.IgnoreQueryFilters().SingleOrDefaultAsync(x =>
                x.CompanyId == participant.CompanyId && x.MeetingRoomId == participant.MeetingRoomId &&
                x.Id == participant.InvitationId, ct);
            if (invite is null || (invitationHash is not null && invite.TokenHash != invitationHash) ||
                participant.RemovedAtUtc is not null || participant.GuestSessionExpiresAtUtc is null ||
                participant.GuestSessionExpiresAtUtc <= DateTime.UtcNow)
                throw InvalidInvitation();
        }
        else
        {
            if (invitationHash is null) throw InvalidInvitation();
            invite = await db.MeetingInvitations.IgnoreQueryFilters().SingleOrDefaultAsync(x =>
                x.TokenHash == invitationHash, ct);
            if (invite is null || invite.ExpiresAtUtc <= DateTime.UtcNow || invite.UseCount >= invite.MaxUses)
                throw InvalidInvitation();
        }

        if (invite.RevokedAtUtc is not null) throw InvalidInvitation();
        var room = await db.MeetingRooms.IgnoreQueryFilters().SingleOrDefaultAsync(x =>
            x.CompanyId == invite.CompanyId && x.Id == invite.MeetingRoomId, ct);
        if (room is null || room.Status is not (MeetingRoomStatus.Created or MeetingRoomStatus.Active))
            throw InvalidInvitation();
        if (!await HostAllowedAsync(room, ct)) throw InvalidInvitation();
        if (room.Status == MeetingRoomStatus.Created)
            throw new RequestFailureException(409, "The host has not started the meeting.");
        if (string.IsNullOrWhiteSpace(room.MediaRoomSid)) throw InvalidInvitation();

        var remote = await media.FindAsync(room.MediaRoomName, ct);
        if (remote is null || !string.Equals(remote.Sid, room.MediaRoomSid, StringComparison.Ordinal))
            throw new RequestFailureException(409, "The media room is no longer available.");

        var now = DateTime.UtcNow;
        // Recheck time-sensitive credentials after the remote request.
        if (participant is null)
        {
            if (invite.ExpiresAtUtc <= now) throw InvalidInvitation();
            var name = request.DisplayName?.Trim();
            if (string.IsNullOrWhiteSpace(name) || name.Length > 100 || name.Any(char.IsControl) ||
                request.TranscriptionConsent is null)
                throw new RequestFailureException(400, "A display name and transcription choice are required.");
            var participantId = Guid.NewGuid();
            participant = new MeetingParticipant
            {
                Id = participantId, CompanyId = room.CompanyId, MeetingRoomId = room.Id,
                InvitationId = invite.Id, Kind = MeetingParticipantKind.Guest, DisplayName = name,
                MediaIdentity = $"guest-{participantId:N}", GuestSessionTokenHash = sessionHash,
                GuestSessionExpiresAtUtc = now.AddHours(24)
            };
            invite.UseCount++;
            db.MeetingParticipants.Add(participant);
        }
        else if (participant.GuestSessionExpiresAtUtc <= now)
            throw InvalidInvitation();

        if (request.TranscriptionConsent == true &&
            (participant.TranscriptionConsentAtUtc is null || participant.TranscriptionConsentWithdrawnAtUtc is not null))
        {
            participant.TranscriptionConsentAtUtc = now;
            participant.TranscriptionConsentWithdrawnAtUtc = null;
        }
        else if (request.TranscriptionConsent == false && participant.TranscriptionConsentWithdrawnAtUtc is null)
            participant.TranscriptionConsentWithdrawnAtUtc = now;

        var connection = tokens.IssueParticipant(room.MediaRoomName, participant.MediaIdentity, participant.DisplayName);
        try
        {
            await db.SaveChangesAsync(ct);
            await tx.CommitAsync(ct);
        }
        catch (DbUpdateConcurrencyException)
        {
            throw new RequestFailureException(409, "Invitation changed. Retry with the same guest session.");
        }
        return new(room.Id, participant.Id, participant.MediaIdentity, participant.DisplayName, false,
            participant.TranscriptionConsentAtUtc is not null && participant.TranscriptionConsentWithdrawnAtUtc is null,
            connection.ServerUrl, connection.ParticipantToken, connection.ExpiresAt);
    }

    public async Task<MeetingConsentResponse> UpdateConsentAsync(UpdateGuestConsentRequest request, CancellationToken ct)
    {
        if (request.TranscriptionConsent is not bool consent)
            throw new RequestFailureException(400, "An explicit transcription choice is required.");
        await using var tx = await db.Database.BeginTransactionAsync(IsolationLevel.Serializable, ct);
        var (participant, room, invite) = await ResolveGuestSessionAsync(request.GuestSessionToken, ct);
        var canWithdraw = !consent && room.CaptureSealedAtUtc == null &&
            room.Status is (MeetingRoomStatus.Ending or MeetingRoomStatus.Ended);
        if ((room.Status != MeetingRoomStatus.Active && !canWithdraw) ||
            (consent && (invite.RevokedAtUtc is not null || participant.RemovedAtUtc is not null ||
                         participant.GuestSessionExpiresAtUtc <= DateTime.UtcNow ||
                         !await HostAllowedAsync(room, ct))))
            throw InvalidInvitation();

        var result = MeetingConsent.Apply(participant, consent);
        await db.SaveChangesAsync(ct);
        await tx.CommitAsync(ct);
        return result;
    }

    public async Task LeaveAsync(LeaveMeetingGuestRequest request, CancellationToken ct)
    {
        await using var tx = await db.Database.BeginTransactionAsync(IsolationLevel.Serializable, ct);
        var (participant, room, _) = await ResolveGuestSessionAsync(request.GuestSessionToken, ct);
        // A guest may leave even when their invitation was revoked. They
        // cannot use this operation to disconnect anybody else's identity.
        if (room.Status == MeetingRoomStatus.Active)
        {
            var remote = await media.FindAsync(room.MediaRoomName, ct);
            if (remote is not null && string.Equals(remote.Sid, room.MediaRoomSid, StringComparison.Ordinal))
                await media.RemoveParticipantAsync(room.MediaRoomName, participant.MediaIdentity, ct);
        }
        await tx.CommitAsync(ct);
    }

    private async Task<(MeetingParticipant Participant, MeetingRoom Room, MeetingInvitation Invite)> ResolveGuestSessionAsync(
        string secret, CancellationToken ct)
    {
        var hash = Hash(secret);
        var participant = await db.MeetingParticipants.IgnoreQueryFilters().SingleOrDefaultAsync(x =>
            x.Kind == MeetingParticipantKind.Guest && x.GuestSessionTokenHash == hash, ct)
            ?? throw InvalidInvitation();
        var room = await db.MeetingRooms.IgnoreQueryFilters().SingleOrDefaultAsync(x =>
            x.CompanyId == participant.CompanyId && x.Id == participant.MeetingRoomId, ct)
            ?? throw InvalidInvitation();
        var invite = await db.MeetingInvitations.IgnoreQueryFilters().SingleOrDefaultAsync(x =>
            x.CompanyId == participant.CompanyId && x.MeetingRoomId == room.Id &&
            x.Id == participant.InvitationId, ct)
            ?? throw InvalidInvitation();
        return (participant, room, invite);
    }

    private async Task<bool> HostAllowedAsync(MeetingRoom room, CancellationToken ct)
    {
        var grants = await permissionReader.LoadAsync(room.CompanyId, room.HostEmployeeId, ct);
        return grants is not null && grants.Allows(MeetingPermission.ManageLiveSessions) &&
            await projects.ReadProjectAsync(room.CompanyId, room.HostEmployeeId, room.ProjectId, ct) is not null;
    }

    private async Task<MeetingRoom> RequireHostAsync(Guid id, CancellationToken ct)
    {
        var grants = await permissions.GetForEmployeeAsync(tenant.CompanyId, employee.EmployeeId, ct);
        if (!grants.Contains(MeetingPermission.ManageLiveSessions))
            throw new RequestFailureException(403, "Meeting management permission is required.");
        var room = await db.MeetingRooms.AsNoTracking().SingleOrDefaultAsync(x =>
            x.CompanyId == tenant.CompanyId && x.Id == id, ct)
            ?? throw new RequestFailureException(404, "Meeting room was not found.");
        if (await projects.ReadProjectAsync(tenant.CompanyId, employee.EmployeeId, room.ProjectId, ct) is null)
            throw new RequestFailureException(404, "Project was not found.");
        if (room.HostEmployeeId != employee.EmployeeId)
            throw new RequestFailureException(403, "Only the host can manage invitations.");
        return room;
    }

    private static string Hash(string? secret)
    {
        if (secret is not { Length: 64 } || !secret.All(char.IsAsciiHexDigit))
            throw InvalidInvitation();
        return Convert.ToHexString(SHA256.HashData(Convert.FromHexString(secret)));
    }

    private static RequestFailureException InvalidInvitation() => new(403, "Guest invitation or session is unavailable.");
    private static MeetingInvitationResponse Map(MeetingInvitation row) =>
        new(row.Id, row.CreatedAtUtc, row.ExpiresAtUtc, row.RevokedAtUtc, row.MaxUses, row.UseCount);
}
