namespace SynTrace.Application.Contracts.Meetings;

public sealed record MeetingFinalizationState(Guid MeetingId, string MeetingStatus, string ProcessingStatus,
    long TranscriptSequence, DateTimeOffset? CaptureSealedAtUtc, bool CaptureIncomplete,
    string? AnalysisSourceId, bool IsBusy, string? Error);
