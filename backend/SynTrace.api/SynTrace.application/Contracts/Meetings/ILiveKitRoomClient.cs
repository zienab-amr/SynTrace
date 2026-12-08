namespace SynTrace.Application.Contracts.Meetings;

public sealed record LiveKitMediaRoom(string Sid, string Name);

// Internal server-to-server operations only. Room names must be generated
// by SynTrace and resolved after the caller's room authorization.
public interface ILiveKitRoomClient
{
    Task<LiveKitMediaRoom> CreateAsync(string roomName, CancellationToken ct);
    Task<LiveKitMediaRoom?> FindAsync(string roomName, CancellationToken ct);
    Task DeleteAsync(string roomName, CancellationToken ct);
    Task<IReadOnlyList<string>> ListParticipantIdentitiesAsync(string roomName, CancellationToken ct);
    Task RemoveParticipantAsync(string roomName, string participantIdentity, CancellationToken ct);
}
