namespace SynTrace.Application.DTOs.Responses;

public sealed record RequirementGitHubLinkDTO(string LinkId, Guid RequirementId, Guid EvidenceId,
    int SourceVersion, string BindingId, long RepositoryId, string Repository, string Kind,
    string EntityId, long ConfirmedGitHubSourceVersion, long CurrentGitHubSourceVersion,
    string State, string? Label, string? ActivityState, string? MergedAt, string? Url,
    IReadOnlyList<string>? ChangedFiles, bool? FilesMayBeIncomplete,
    DateTime CreatedAtUtc, string? CreatedByEmployeeId);

public sealed record RequirementGitHubLinksPageDTO(IReadOnlyList<RequirementGitHubLinkDTO> Items,
    int Offset, int Limit, int Total, int? NextOffset);
