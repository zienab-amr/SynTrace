using System.ComponentModel.DataAnnotations;

namespace SynTrace.Application.DTOs.Requests;

public sealed record JiraWriteTargetRequest(
    [Required, StringLength(16)] string Operation,
    [StringLength(64)] string? IssueKey);

public sealed class JiraWriteAuthorizationRequest
{
    [Required, StringLength(450)] public string ProjectId { get; set; } = "";
    [Required, MinLength(1), MaxLength(20)]
    public IReadOnlyList<JiraWriteTargetRequest> Actions { get; set; } = [];
}
