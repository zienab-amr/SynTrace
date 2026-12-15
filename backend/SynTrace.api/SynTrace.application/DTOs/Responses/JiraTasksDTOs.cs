namespace SynTrace.Application.DTOs.Responses;

public sealed record JiraTaskProjectDTO(string Id, string Name);
public sealed record JiraTaskAssigneeDTO(string AccountId, string? DisplayName);
public sealed record JiraTaskSprintDTO(string Id, string? Name, string? State,
    DateTime? StartDate, DateTime? EndDate);

public sealed record JiraTaskDTO(
    string Id, string ExternalId, string Key, string? Summary, string? Description,
    string? Status, string? IssueTypeId, string? IssueType, string? PriorityId, string? Priority,
    string? JiraProjectId, string? JiraProjectKey, IReadOnlyList<JiraTaskProjectDTO> Projects,
    JiraTaskAssigneeDTO? Assignee, DateOnly? DueDate, IReadOnlyList<string>? SprintIds,
    IReadOnlyList<JiraTaskSprintDTO>? Sprints, DateTime? SourceUpdatedAt, DateTime UpdatedAt, string? JiraUrl);

public sealed record JiraTaskPageDTO(
    IReadOnlyList<JiraTaskDTO> Items, int Offset, int Limit, int TotalCount, int? NextOffset,
    string SyncStatus, DateTime? LastSyncedAt);
