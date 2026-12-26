namespace SynTrace.Application.DTOs.Responses;
public sealed record NotificationDTO(string Id, string Source, string EventType,
    string Title, string Description, string? ProjectId, string? ResourceId,
    DateTime CreatedAtUtc, DateTime? ReadAtUtc, bool IsRead);
public sealed record NotificationPageDTO(IReadOnlyList<NotificationDTO> Items, int Offset,
    int Limit, int TotalCount, int? NextOffset, int UnreadCount);
public sealed record NotificationPreferencesDTO(bool JiraEnabled, bool GitHubEnabled, bool InternalEnabled);
