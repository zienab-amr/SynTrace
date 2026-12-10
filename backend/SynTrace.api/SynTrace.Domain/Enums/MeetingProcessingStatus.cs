namespace SynTrace.Domain.Enums;

// Independent of the media room lifecycle.
public enum MeetingProcessingStatus
{
    NotStarted = 0,
    Running = 1,
    Finalizing = 2,
    Completed = 3,
    Failed = 4
}
