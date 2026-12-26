namespace SynTrace.Application.DTOs.Responses;

public sealed record DashboardMetric<T>(string State, T? Data, string? Reason = null)
    where T : class;

public sealed record DashboardGroupCount(string? Key, int Count);
public sealed record DashboardProjectCounts(int Total, int Active, int Completed,
    int NotStarted, int OnHold, int Cancelled, int Archived);
public sealed record DashboardPeopleCounts(int Total);
public sealed record DashboardClientCounts(int Total, int Active, int Archived, int Blocked);
public sealed record DashboardIssueCounts(int Total, int Bugs, int UnknownIssueType,
    int Overdue, int UnknownOverdueStatus,
    IReadOnlyList<DashboardGroupCount> ByStatus,
    IReadOnlyList<DashboardGroupCount> ByPriority,
    IReadOnlyList<DashboardGroupCount> ByIssueType,
    IReadOnlyList<DashboardGroupCount> ByStatusCategory,
    string SyncStatus, DateTime? LastSyncedAt);
public sealed record DashboardSprintCounts(int Total, int Active, int Future, int Closed, int Other,
    int IssuesWithUnknownSprintMembership, string SyncStatus, DateTime? LastSyncedAt);
public sealed record DashboardGitHubCounts(int Repositories, int ReadyRepositories,
    int Commits, int PullRequests, DateTime? OldestSuccessfulSyncAt);
public sealed record DashboardStatisticsDTO(string? ProjectId, DateOnly? From, DateOnly? To,
    DateTime GeneratedAtUtc, DateOnly OverdueAsOfUtc,
    DashboardMetric<DashboardProjectCounts> Projects,
    DashboardMetric<DashboardPeopleCounts> Employees,
    DashboardMetric<DashboardClientCounts> Clients,
    DashboardMetric<DashboardIssueCounts> Tasks,
    DashboardMetric<DashboardIssueCounts> MyTasks,
    DashboardMetric<DashboardSprintCounts> Sprints,
    DashboardMetric<DashboardGitHubCounts> GitHub);
