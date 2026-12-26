namespace SynTrace.Application.Contracts.Meetings;

public sealed record ActiveMeetingCapture(Guid MeetingId, DateTimeOffset StartedAtUtc);
public sealed record ActiveMeetingCapturePage(IReadOnlyList<ActiveMeetingCapture> Items, int Page, bool HasMore);
public sealed record MeetingCaptureConnection(Guid MeetingId, Guid WorkerParticipantId, string ParticipantIdentity,
    DateTimeOffset StartedAtUtc, string ServerUrl, string ParticipantToken, DateTimeOffset ExpiresAt);
public sealed record MeetingCaptureSpeaker(Guid ParticipantId, string ParticipantIdentity,
    DateTimeOffset ConsentAtUtc);
public sealed record MeetingCapturePolicy(Guid MeetingId, DateTimeOffset StartedAtUtc,
    DateTimeOffset CheckedAtUtc, IReadOnlyList<MeetingCaptureSpeaker> Speakers,
    DateTimeOffset? CaptureStopAtUtc = null);
public sealed record FinalTranscriptSegment(string ParticipantIdentity, string SourceSegmentId,
    long StartOffsetMs, long EndOffsetMs, string Text, DateTimeOffset ConsentAtUtc, string? Language = null);
public sealed record SubmitMeetingTranscriptRequest(Guid WorkerParticipantId, IReadOnlyList<FinalTranscriptSegment> Segments);
public sealed record TranscriptSegmentReceipt(string ParticipantIdentity, string SourceSegmentId, long? SequenceNumber, string Status);
public sealed record SubmitMeetingTranscriptResponse(IReadOnlyList<TranscriptSegmentReceipt> Items);
public sealed record MeetingTranscriptItem(Guid Id, long SequenceNumber, Guid ParticipantId, string DisplayName,
    long StartOffsetMs, long EndOffsetMs, string Text, string? Language, DateTimeOffset ReceivedAtUtc);
public sealed record MeetingTranscriptPage(IReadOnlyList<MeetingTranscriptItem> Items, long NextAfter, bool HasMore);

public sealed record CompleteMeetingCaptureRequest(Guid WorkerParticipantId, bool? FullyFlushed);
public sealed record CompleteMeetingCaptureResponse(Guid MeetingId, long TranscriptSequence,
    DateTimeOffset SealedAtUtc, bool CaptureIncomplete);

public interface IMeetingTranscriptService
{
    Task<ActiveMeetingCapturePage> ListActiveAsync(int page, int pageSize, CancellationToken ct);
    Task<MeetingCaptureConnection> ConnectWorkerAsync(Guid id, CancellationToken ct);
    Task<MeetingCapturePolicy> GetCapturePolicyAsync(Guid id, CancellationToken ct);
    Task<MeetingCapturePolicy> GetDrainPolicyAsync(Guid id, CancellationToken ct);
    Task<SubmitMeetingTranscriptResponse> SubmitAsync(Guid id, SubmitMeetingTranscriptRequest request, CancellationToken ct);
    Task<CompleteMeetingCaptureResponse> CompleteCaptureAsync(Guid id, CompleteMeetingCaptureRequest request, CancellationToken ct);
    Task<MeetingTranscriptPage> ReadAsync(Guid id, long after, int take, CancellationToken ct);
}
