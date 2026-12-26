using System.ComponentModel.DataAnnotations;

namespace SynTrace.Application.DTOs.Requests;

public sealed record LinkRequirementGitHubRequest(Guid ExpectedEvidenceId,
    [param: Required, StringLength(64)] string BindingId,
    [param: Required, StringLength(24)] string Kind,
    [param: Required, StringLength(128)] string EntityId,
    long ExpectedGitHubSourceVersion);
