namespace SynTrace.Application.Contracts.Meetings;

public sealed record CreateMeetingRoomRequest(string ProjectId, string Title, Guid? RequestId = null);

public sealed record MeetingRoomResponse(
    Guid Id,
    string ProjectId,
    string Title,
    string HostEmployeeId,
    bool IsHost,
    string Status,
    string ProcessingStatus,
    DateTime CreatedAtUtc,
    DateTime? StartedAtUtc,
    DateTime? EndedAtUtc);

public sealed record MeetingRoomPage(
    IReadOnlyList<MeetingRoomResponse> Items, int Page, int PageSize, int TotalCount);

// Null consent is allowed on reconnect only after the participant made a choice.
public sealed record JoinMeetingRoomRequest(bool? TranscriptionConsent = null);

public sealed record JoinMeetingRoomResponse(
    Guid MeetingId,
    Guid ParticipantId,
    string ParticipantIdentity,
    string DisplayName,
    bool IsHost,
    bool TranscriptionConsent,
    string ServerUrl,
    string ParticipantToken,
    DateTimeOffset ExpiresAt);

public interface IMeetingRoomService
{
    Task<MeetingRoomResponse> CreateAsync(CreateMeetingRoomRequest request, CancellationToken ct);
    Task<MeetingRoomResponse> GetAsync(Guid id, CancellationToken ct);
    Task<MeetingRoomPage> ListAsync(string projectId, int page, int pageSize, CancellationToken ct);
    Task<MeetingRoomResponse> StartAsync(Guid id, CancellationToken ct);
    Task<JoinMeetingRoomResponse> JoinAsync(Guid id, JoinMeetingRoomRequest request, CancellationToken ct);
    Task LeaveAsync(Guid id, CancellationToken ct);
    Task<MeetingRoomResponse> EndAsync(Guid id, CancellationToken ct);
    Task<MeetingRoomResponse> CancelAsync(Guid id, CancellationToken ct);
}
