using System.ComponentModel.DataAnnotations;

namespace SynTrace.Application.DTOs.Requests;

public sealed record LinkRequirementGitHubRequest(Guid ExpectedEvidenceId,
    [property: Required, StringLength(64)] string BindingId,
    [property: Required, StringLength(24)] string Kind,
    [property: Required, StringLength(128)] string EntityId,
    long ExpectedGitHubSourceVersion);
