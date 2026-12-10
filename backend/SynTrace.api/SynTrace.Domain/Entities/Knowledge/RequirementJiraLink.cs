namespace SynTrace.Domain.Entities.Knowledge;

// A confirmed link is tied to one evidence revision and Jira connection.
// It never proves implementation, test coverage or delivery.
public sealed class RequirementJiraLink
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
    public string CreatedByEmployeeId { get; set; } = null!;
    public DateTime CreatedAtUtc { get; set; }
}
