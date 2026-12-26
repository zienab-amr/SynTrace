using System.ComponentModel.DataAnnotations;

namespace SynTrace.Application.DTOs.Requests;

public sealed record CreateRequirementTestCaseRequest(Guid RequestId, Guid ExpectedEvidenceId,
    [param: Required, StringLength(200)] string Title,
    [param: Required, StringLength(4000)] string Steps,
    [param: Required, StringLength(2000)] string ExpectedResult);

public sealed record RecordRequirementTestExecutionRequest(Guid RequestId, Guid ExpectedEvidenceId,
    [param: Required, StringLength(16)] string Outcome,
    [param: Required, StringLength(2000)] string ObservedResult,
    [param: Required, StringLength(4000)] string EvidenceNote);
