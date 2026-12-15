using System.ComponentModel.DataAnnotations;

namespace SynTrace.Application.DTOs.Requests;

public sealed class KnowledgeGraphQuery
{
    [StringLength(450)] public string? ProjectId { get; set; }
    [StringLength(200)] public string? Search { get; set; }
    [StringLength(32)] public string? NodeType { get; set; }
    [Range(1, 200)] public int Limit { get; set; } = 100;
    [Range(1, 2)] public int Depth { get; set; } = 1;
}
