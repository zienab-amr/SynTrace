namespace SynTrace.Domain.Entities.Jira;

public sealed class MeetingPublication
{
    public Guid Id { get; set; }
    public string LogicalKey { get; set; } = "";
    public string RequestKey { get; set; } = "";
    public string CompanyId { get; set; } = "";
    public string EmployeeId { get; set; } = "";
    public string MeetingId { get; set; } = "";
    public string DraftId { get; set; } = "";
    public string ItemId { get; set; } = "";
    public string MeetingProject { get; set; } = "";
    public string JiraProjectId { get; set; } = "";
    public string JiraProjectKey { get; set; } = "";
    public string ConnectionId { get; set; } = "";
    public string CloudId { get; set; } = "";
    public string JiraAccountId { get; set; } = "";
    public int ApprovedRevision { get; set; }
    public Guid RequestId { get; set; }
    public string PayloadFingerprint { get; set; } = "";
    public string PayloadJson { get; set; } = "";
    public string ParentIssueTypeId { get; set; } = "";
    public string? SubtaskIssueTypeId { get; set; }
    public string State { get; set; } = "";
    public DateTime CreatedAtUtc { get; set; }
}
