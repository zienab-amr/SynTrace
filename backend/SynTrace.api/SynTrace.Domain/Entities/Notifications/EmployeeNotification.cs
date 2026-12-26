namespace SynTrace.Domain.Entities.Notifications;

public sealed class EmployeeNotification
{
    public string Id { get; set; } = null!;
    public string CompanyId { get; set; } = null!;
    public string EmployeeId { get; set; } = null!;
    public string Source { get; set; } = null!;
    public string EventType { get; set; } = null!;
    public string Title { get; set; } = null!;
    public string Description { get; set; } = null!;
    public string? ProjectId { get; set; }
    public string? ResourceId { get; set; }
    public string? JiraConnectionId { get; set; }
    public string? JiraProjectExternalId { get; set; }
    public string? GitHubBindingId { get; set; }
    public DateTime CreatedAtUtc { get; set; }
    public DateTime? ReadAtUtc { get; set; }
}

public sealed class NotificationPreference
{
    public string EmployeeId { get; set; } = null!;
    public string CompanyId { get; set; } = null!;
    public bool JiraEnabled { get; set; } = true;
    public bool GitHubEnabled { get; set; } = true;
    public bool InternalEnabled { get; set; } = true;
}
