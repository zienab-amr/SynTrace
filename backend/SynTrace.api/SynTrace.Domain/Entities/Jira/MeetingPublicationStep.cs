namespace SynTrace.Domain.Entities.Jira;

public sealed class MeetingPublicationStep
{
    public Guid PublicationId { get; set; }
    public int StepIndex { get; set; }
    public int? ParentStepIndex { get; set; }
    public string Operation { get; set; } = "";
    public string PayloadJson { get; set; } = "";
    public string StepFingerprint { get; set; } = "";
    public string CorrelationMarker { get; set; } = "";
    public string State { get; set; } = "";
    public Guid? AttemptId { get; set; }
    public DateTime CreatedAtUtc { get; set; }
    public DateTime? AttemptStartedAtUtc { get; set; }
    public DateTime? CompletedAtUtc { get; set; }
    public int? HttpStatus { get; set; }
    public string? ResultIssueId { get; set; }
    public string? ResultIssueKey { get; set; }
}
