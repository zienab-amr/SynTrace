namespace SynTrace.Application.DTOs.Responses;

public sealed record RequirementRevisionChangeDTO(int? PreviousSourceVersion, Guid? PreviousEvidenceId,
    string? PreviousRequirement, string CurrentRequirement, bool? TextChanged, bool? QuoteChanged,
    string State);

public sealed record RequirementJiraImpactItemDTO(string IssueId, string IssueKey, string? Summary,
    string? IssueType, string? Status, bool IsDefect, string Reason = "requirementRevisionChanged");
public sealed record RequirementJiraImpactDTO(string State, int? Total,
    IReadOnlyList<RequirementJiraImpactItemDTO> Items, bool Limited);

public sealed record RequirementGitHubImpactItemDTO(string BindingId, string Repository, string Kind,
    string EntityId, long CurrentGitHubSourceVersion, string Reason);
public sealed record RequirementGitHubImpactDTO(string State, bool CanReadActivity, bool CanReadCode,
    int? Total, IReadOnlyList<RequirementGitHubImpactItemDTO> Items, bool Limited);

public sealed record RequirementTestImpactItemDTO(Guid TestCaseId, Guid EvidenceId, int SourceVersion,
    string Title, string? LatestOutcome, string Reason = "requirementRevisionChanged");
public sealed record RequirementTestImpactDTO(int Total, IReadOnlyList<RequirementTestImpactItemDTO> Items,
    bool Limited);

public sealed record RequirementImpactDTO(Guid RequirementId, Guid EvidenceId, int SourceVersion,
    DateTime CalculatedAtUtc, RequirementRevisionChangeDTO Change, RequirementJiraImpactDTO Jira,
    RequirementGitHubImpactDTO GitHub, RequirementTestImpactDTO Testing, string State);
