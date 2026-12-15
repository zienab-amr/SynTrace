namespace SynTrace.Application.Contracts.Meetings;

public sealed record MeetingAnalysisSegment(Guid SegmentId, long SequenceNumber, Guid ParticipantId,
    string DisplayName, long StartOffsetMs, long EndOffsetMs, string Text, string? Language);
public sealed record MeetingAnalysisTranscriptPage(Guid MeetingId, string SessionId, string OperationId,
    long FromAfterSequence, long ThroughSequence, long NextAfter, bool HasMore,
    IReadOnlyList<MeetingAnalysisSegment> Items);
