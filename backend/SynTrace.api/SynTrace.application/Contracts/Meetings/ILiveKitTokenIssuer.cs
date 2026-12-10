namespace SynTrace.Application.Contracts.Meetings;

public sealed record LiveKitConnection(string ServerUrl, string ParticipantToken, DateTimeOffset ExpiresAt);

// Only call after the meeting service has resolved and authorized the room and participant.
// These are server-assigned identities; this is not a public token-generation endpoint.
public interface ILiveKitTokenIssuer
{
    LiveKitConnection IssueParticipant(string roomName, string participantIdentity, string displayName);
    LiveKitConnection IssueTranscriptionWorker(string roomName, string participantIdentity);
}
