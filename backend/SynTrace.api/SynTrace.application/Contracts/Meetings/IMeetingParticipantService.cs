namespace SynTrace.Application.Contracts.Meetings;

public sealed record MeetingRoomCapabilities(bool IsHost, bool CanJoin, bool CanManageParticipants,
    bool CanManageInvitations, bool CanUseCopilot, bool CanReadTranscript);

public sealed record MeetingParticipantResponse(Guid Id, string ParticipantIdentity, string DisplayName,
    string Kind, bool IsHost, DateTime? FirstJoinedAtUtc, DateTime? LastLeftAtUtc, DateTime? RemovedAtUtc);

public sealed record MeetingParticipantPage(IReadOnlyList<MeetingParticipantResponse> Items, int Page, int PageSize, int TotalCount);
public sealed record UpdateMeetingConsentRequest(bool? TranscriptionConsent);
public sealed record MeetingConsentResponse(Guid ParticipantId, bool TranscriptionConsent, DateTime? ConsentAtUtc,
    DateTime? WithdrawnAtUtc);

public interface IMeetingParticipantService
{
    Task<MeetingRoomCapabilities> GetCapabilitiesAsync(Guid id, CancellationToken ct);
    Task<MeetingParticipantPage> ListAsync(Guid id, int page, int pageSize, CancellationToken ct);
    Task RemoveAsync(Guid id, Guid participantId, CancellationToken ct);
    Task<MeetingConsentResponse> UpdateOwnConsentAsync(Guid id, UpdateMeetingConsentRequest request, CancellationToken ct);
}
