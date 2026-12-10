namespace SynTrace.Application.DTOs.Responses;

public sealed record RequirementGitHubCandidateDTO(string BindingId, string Repository,
    string Kind, string EntityId, long GitHubSourceVersion, string? Label);
public sealed record RequirementGitHubCandidatesPageDTO(Guid EvidenceId,
    IReadOnlyList<RequirementGitHubCandidateDTO> Items, int Offset, int Limit, int Total, int? NextOffset);
