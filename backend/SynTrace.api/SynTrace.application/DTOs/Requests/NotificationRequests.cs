using System.ComponentModel.DataAnnotations;
namespace SynTrace.Application.DTOs.Requests;

public sealed class NotificationQuery
{
    [Range(0, int.MaxValue - 100)] public int Offset { get; set; }
    [Range(1, 100)] public int Limit { get; set; } = 30;
    public bool? IsRead { get; set; }
    [StringLength(16)] public string? Source { get; set; }
    [StringLength(450)] public string? ProjectId { get; set; }
}
public sealed record SetNotificationReadRequest([property: Required] bool? IsRead);
public sealed record SetNotificationPreferencesRequest(
    [property: Required] bool? JiraEnabled,
    [property: Required] bool? GitHubEnabled,
    [property: Required] bool? InternalEnabled);
