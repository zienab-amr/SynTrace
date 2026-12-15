using System.ComponentModel.DataAnnotations;

namespace SynTrace.Application.DTOs.Requests;

// Choices are untrusted references, never a provider payload. Each is checked
// against the stored action and the actor's current Jira metadata.
public sealed class JiraPreviewMetadataRequest
{
    [Range(1, 20)] public int ExpectedRevision { get; set; }
    [MaxLength(20)] public IReadOnlyList<JiraPreviewActionChoice> Choices { get; set; } = [];
}

public sealed class JiraPreviewActionChoice
{
    [Range(0, 19)] public int ActionIndex { get; set; }
    [StringLength(64)] public string? IssueTypeId { get; set; }
    [StringLength(64)] public string? SubtaskTypeId { get; set; }
    [StringLength(255)] public string? AssigneeAccountId { get; set; }
    [StringLength(64)] public string? TransitionId { get; set; }
    [StringLength(255)] public string? AssigneeSearch { get; set; }
    [Range(0, 999)] public int AssigneeStartAt { get; set; }
}
