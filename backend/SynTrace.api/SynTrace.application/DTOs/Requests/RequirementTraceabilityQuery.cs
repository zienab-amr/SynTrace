using System.ComponentModel.DataAnnotations;
using SynTrace.Domain.Entities.Knowledge;

namespace SynTrace.Application.DTOs.Requests;

public sealed class RequirementTraceabilityQuery
{
    [Required, StringLength(450)] public string ProjectId { get; set; } = string.Empty;
    [StringLength(200)] public string? Search { get; set; }
    public KnowledgeSourceKind? SourceKind { get; set; }
    [Range(0, int.MaxValue - 100)] public int Offset { get; set; }
    [Range(1, 100)] public int Limit { get; set; } = 30;
}
