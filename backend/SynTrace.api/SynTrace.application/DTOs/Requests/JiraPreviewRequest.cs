using System.ComponentModel.DataAnnotations;

namespace SynTrace.Application.DTOs.Requests;

// The user explicitly selects a write request and its candidate targets.
// These selections are not grants. The backend reauthorizes all of them.
public sealed class JiraPreviewRequest
{
    [Required, StringLength(450)] public string ProjectId { get; set; } = "";
    [Required, StringLength(2000)] public string Instruction { get; set; } = "";
    [Required, MinLength(1), MaxLength(20)]
    public IReadOnlyList<JiraWriteTargetRequest> Actions { get; set; } = [];
}
