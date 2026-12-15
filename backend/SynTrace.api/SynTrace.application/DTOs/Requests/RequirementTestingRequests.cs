using System.ComponentModel.DataAnnotations;

namespace SynTrace.Application.DTOs.Requests;

public sealed record CreateRequirementTestCaseRequest(Guid RequestId, Guid ExpectedEvidenceId,
    [property: Required, StringLength(200)] string Title,
    [property: Required, StringLength(4000)] string Steps,
    [property: Required, StringLength(2000)] string ExpectedResult);

public sealed record RecordRequirementTestExecutionRequest(Guid RequestId, Guid ExpectedEvidenceId,
    [property: Required, StringLength(16)] string Outcome,
    [property: Required, StringLength(2000)] string ObservedResult,
    [property: Required, StringLength(4000)] string EvidenceNote);
