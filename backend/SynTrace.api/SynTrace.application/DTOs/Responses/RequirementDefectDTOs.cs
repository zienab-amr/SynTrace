namespace SynTrace.Application.DTOs.Responses;

public sealed record RequirementDefectDTO(string LinkId, Guid RequirementId, Guid EvidenceId,
    int SourceVersion, string IssueKey, string? Summary, string? Priority, string? Status,
    string? StatusCategory, string DefectState, string LinkState, Guid? TestExecutionId,
    Guid? TestCaseId, string? LatestTestOutcome, string RetestState,
    DateTime CreatedAtUtc, string? CreatedByEmployeeId);

public sealed record RequirementDefectsPageDTO(IReadOnlyList<RequirementDefectDTO> Items,
    int Offset, int Limit, int Total, int? NextOffset);
