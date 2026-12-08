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

public interface IMeetingRoomService
{
    Task<MeetingRoomResponse> CreateAsync(CreateMeetingRoomRequest request, CancellationToken ct);
    Task<MeetingRoomResponse> GetAsync(Guid id, CancellationToken ct);
    Task<MeetingRoomPage> ListAsync(string projectId, int page, int pageSize, CancellationToken ct);
    Task<MeetingRoomResponse> StartAsync(Guid id, CancellationToken ct);
    Task<MeetingRoomResponse> CancelAsync(Guid id, CancellationToken ct);
}
