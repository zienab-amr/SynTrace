namespace SynTrace.Domain.Entities.Knowledge;

// Confirmed defect relationship, optionally backed by a failed manual test execution.
// The issue's current state comes from Jira, not from a stored "fixed" flag.
public sealed class RequirementDefectLink
{
    public string Id { get; set; } = null!;
    public string CompanyId { get; set; } = null!;
    public string ProjectId { get; set; } = null!;
    public Guid SourceId { get; set; }
    public Guid RequirementId { get; set; }
    public Guid EvidenceId { get; set; }
    public int SourceVersion { get; set; }
    public string ConnectionId { get; set; } = null!;
    public string JiraIssueId { get; set; } = null!;
    public string IssueExternalId { get; set; } = null!;
    public Guid? TestExecutionId { get; set; }
    public string CreatedByEmployeeId { get; set; } = null!;
    public DateTime CreatedAtUtc { get; set; }
}
