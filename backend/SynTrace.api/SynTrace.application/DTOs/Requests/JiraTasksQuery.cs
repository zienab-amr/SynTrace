using System.ComponentModel.DataAnnotations;

namespace SynTrace.Application.DTOs.Requests;

public sealed class JiraTasksQuery
{
    [Range(0, int.MaxValue - 100)] public int Offset { get; set; }
    [Range(1, 100)] public int Limit { get; set; } = 30;
    [StringLength(200)] public string? Search { get; set; }
    [StringLength(450)] public string? ProjectId { get; set; }
    [StringLength(128)] public string? Status { get; set; }
    [StringLength(256)] public string? IssueType { get; set; }
    [StringLength(256)] public string? Priority { get; set; }
    [StringLength(128)] public string? AssigneeAccountId { get; set; }
    [StringLength(64)] public string? SprintId { get; set; }
    public DateOnly? DueFrom { get; set; }
    public DateOnly? DueTo { get; set; }
    [StringLength(20)] public string SortBy { get; set; } = "updatedAt";
    [StringLength(4)] public string SortDirection { get; set; } = "desc";
}
