namespace SynTrace.Domain.Entities.Jira;

// Append-only draft revisions. Never an execution record or a Jira credential.
public sealed class JiraWritePreviewRevision
{
    public Guid PreviewId { get; set; }
    public int Revision { get; set; }
    public string CompanyId { get; set; } = string.Empty;
    public string EmployeeId { get; set; } = string.Empty;
    public string ProjectId { get; set; } = string.Empty;
    public string Status { get; set; } = string.Empty;
    public string ScopeJson { get; set; } = string.Empty;
    public string ActionsJson { get; set; } = string.Empty;
    public string? ConfirmationJson { get; set; }
    public DateTime CreatedAtUtc { get; set; }
    public DateTime ExpiresAtUtc { get; set; }
}
