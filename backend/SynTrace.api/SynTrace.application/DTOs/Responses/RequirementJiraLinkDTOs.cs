namespace SynTrace.Application.DTOs.Responses;

public sealed record RequirementJiraLinkDTO(string LinkId, Guid RequirementId, Guid EvidenceId,
    int SourceVersion, string IssueKey, string? Summary, string? IssueType, string? Status,
    string? StatusCategory, string State, DateTime CreatedAtUtc, string? CreatedByEmployeeId);
public sealed record RequirementJiraLinksPageDTO(IReadOnlyList<RequirementJiraLinkDTO> Items,
    int Offset, int Limit, int Total, int? NextOffset);
