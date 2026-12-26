using System.ComponentModel.DataAnnotations;

namespace SynTrace.Application.DTOs.Requests;

public sealed class DashboardStatisticsQuery
{
    [StringLength(450)] public string? ProjectId { get; set; }
    // Inclusive UTC calendar dates. Applied to Jira source-update timestamps only;
    // project, people, client, sprint and GitHub totals are current snapshots.
    public DateOnly? From { get; set; }
    public DateOnly? To { get; set; }
}
