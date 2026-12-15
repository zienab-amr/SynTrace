namespace SynTrace.Domain.Entities;

public class JiraIssue : ITenantOwned
{
    public string Id { get; set; } = Guid.NewGuid().ToString();
    public string CompanyId { get; set; } = string.Empty;
    public string ExternalId { get; set; } = string.Empty;
    public string Key { get; set; } = string.Empty;
    public string? ProjectExternalId { get; set; }
    public string? ProjectKey { get; set; }
    public string? Summary { get; set; }
    public string? Description { get; set; }
    // Null parent with ParentKnown=true is an explicitly observed root.
    public bool ParentKnown { get; set; }
    public string? ParentExternalId { get; set; }
    public string? IssueTypeId { get; set; }
    public string? IssueType { get; set; }
    public string? PriorityId { get; set; }
    public string? Priority { get; set; }
    public DateOnly? DueDate { get; set; }
    // Null = not synchronized/unknown; [] = known to have no sprint.
    // A JSON array of exact external IDs, including historical sprint memberships.
    public string? SprintIdsJson { get; set; }
    public string? Status { get; set; }
    public string? StatusCategory { get; set; }
    public string? AssigneeAccountId { get; set; }
    public DateTime? SourceUpdatedAt { get; set; }
    public DateTime CreatedAt { get; set; } = DateTime.UtcNow;
    public DateTime UpdatedAt { get; set; } = DateTime.UtcNow;
}
