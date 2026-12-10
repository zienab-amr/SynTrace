namespace SynTrace.Domain.Entities.Jira;

// Durable journal; one row per confirmed revision and deterministic step ordinal.
// No credentials or provider request bodies are duplicated in this table.
public sealed class JiraExecutionStep
{
    public Guid PreviewId { get; set; }
    public int Revision { get; set; }
    public int StepIndex { get; set; }
    public int ActionIndex { get; set; }
    public int? ParentStepIndex { get; set; }
    public string Operation { get; set; } = "";
    public string PlanFingerprint { get; set; } = "";
    public string StepFingerprint { get; set; } = "";
    public string? TargetIssueId { get; set; }
    public string? TargetIssueKey { get; set; }
    public string State { get; set; } = "pending";
    public Guid? AttemptId { get; set; }
    public DateTime CreatedAtUtc { get; set; }
    public DateTime? AttemptStartedAtUtc { get; set; }
    public DateTime? CompletedAtUtc { get; set; }
    public int? HttpStatus { get; set; }
    public string? ResultIssueId { get; set; }
    public string? ResultIssueKey { get; set; }
    public string? ResultCommentId { get; set; }
}
