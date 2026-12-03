namespace SynTrace.Application.DTOs.Responses;

public sealed record RequirementTestExecutionDTO(Guid ExecutionId, Guid TestCaseId,
    int Sequence, string Outcome, string ObservedResult, string EvidenceNote,
    DateTime RecordedAtUtc, string? RecordedByEmployeeId, string EvidenceType = "manualReported");

public sealed record RequirementTestCaseDTO(Guid TestCaseId, Guid RequirementId, Guid EvidenceId,
    int SourceVersion, string Title, string Steps, string ExpectedResult,
    string State, DateTime CreatedAtUtc, string? CreatedByEmployeeId,
    RequirementTestExecutionDTO? LatestExecution);

public sealed record RequirementTestCasesPageDTO(IReadOnlyList<RequirementTestCaseDTO> Items,
    int Offset, int Limit, int Total, int? NextOffset);
public sealed record RequirementTestExecutionsPageDTO(IReadOnlyList<RequirementTestExecutionDTO> Items,
    int Offset, int Limit, int Total, int? NextOffset);
