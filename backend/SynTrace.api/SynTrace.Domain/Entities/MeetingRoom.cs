using SynTrace.Domain.Enums;

namespace SynTrace.Domain.Entities;

public sealed class MeetingRoom : ITenantOwned
{
    public Guid Id { get; set; } = Guid.NewGuid();
    public string CompanyId { get; set; } = null!;
    public string ProjectId { get; set; } = null!;
    public string HostEmployeeId { get; set; } = null!;
    public string Title { get; set; } = null!;
    public string MediaRoomName { get; set; } = null!;
    public string? MediaRoomSid { get; set; }
    public MeetingRoomStatus Status { get; set; } = MeetingRoomStatus.Created;
    public MeetingProcessingStatus ProcessingStatus { get; set; } = MeetingProcessingStatus.NotStarted;
    public string? AiSessionId { get; set; }
    public bool UseIncrementalAiTranscript { get; set; }
    public long AiAnalyzedSequence { get; set; }
    public bool AiAnalysisInFlight { get; set; }
    public Guid? AiOperationId { get; set; }
    public string? AiOperationKind { get; set; }
    public string? AiOperationStage { get; set; }
    public long? AiOperationThroughSequence { get; set; }
    public DateTime? AiOperationCheckedAtUtc { get; set; }
    public Guid? AiRecoveredOperationId { get; set; }
    public DateTime? AiLastAttemptAtUtc { get; set; }
    public string? AiAnalysisError { get; set; }
    public string? AnalysisSourceId { get; set; }
    public DateTime? MediaLastCheckedAtUtc { get; set; }
    public DateTime? CaptureStopAtUtc { get; set; }
    public DateTime? CaptureSealedAtUtc { get; set; }
    public bool CaptureIncomplete { get; set; }
    public DateTime? FinalizationAttemptAtUtc { get; set; }
    public long NextTranscriptSequence { get; set; } = 1;
    public DateTime CreatedAtUtc { get; set; } = DateTime.UtcNow;
    public DateTime? StartedAtUtc { get; set; }
    public DateTime? EndedAtUtc { get; set; }
    public byte[] RowVersion { get; set; } = [];
}
