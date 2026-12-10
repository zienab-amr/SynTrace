namespace SynTrace.Application.Contracts.Meetings;

public sealed record CreateMeetingInvitationRequest(int ExpiresInMinutes = 60, int MaxUses = 1);
public sealed record MeetingInvitationResponse(Guid Id, DateTime CreatedAtUtc, DateTime ExpiresAtUtc,
    DateTime? RevokedAtUtc, int MaxUses, int UseCount);
public sealed record CreateMeetingInvitationResponse(MeetingInvitationResponse Invitation, string InvitationToken);
public sealed record MeetingInvitationPage(IReadOnlyList<MeetingInvitationResponse> Items, int Page, int PageSize, int TotalCount);

// The browser creates a cryptographically random 32-byte hex session secret
// before its first join and retains it only for this meeting. Retries reuse it.
public sealed record JoinMeetingGuestRequest(string GuestSessionToken, string? InvitationToken = null,
    string? DisplayName = null, bool? TranscriptionConsent = null);

public interface IMeetingGuestService
{
    Task<CreateMeetingInvitationResponse> CreateInvitationAsync(Guid id, CreateMeetingInvitationRequest request, CancellationToken ct);
    Task<MeetingInvitationPage> ListInvitationsAsync(Guid id, int page, int pageSize, CancellationToken ct);
    Task<MeetingInvitationResponse> RevokeInvitationAsync(Guid id, Guid invitationId, CancellationToken ct);
    Task<JoinMeetingRoomResponse> JoinAsync(JoinMeetingGuestRequest request, CancellationToken ct);
    Task<MeetingConsentResponse> UpdateConsentAsync(UpdateGuestConsentRequest request, CancellationToken ct);
    Task LeaveAsync(LeaveMeetingGuestRequest request, CancellationToken ct);
}

public sealed record UpdateGuestConsentRequest(string GuestSessionToken, bool? TranscriptionConsent);
public sealed record LeaveMeetingGuestRequest(string GuestSessionToken);
