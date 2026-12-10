using System.ComponentModel.DataAnnotations;

namespace SynTrace.Application.DTOs.Requests;

public sealed class JiraPreviewRevisionRequest
{
    [Range(1, 20)] public int ExpectedRevision { get; set; }
    [Required, StringLength(2000)] public string Instruction { get; set; } = "";
}

public sealed class DiscardJiraPreviewRequest
{
    [Range(1, 20)] public int ExpectedRevision { get; set; }
}
