using System.ComponentModel.DataAnnotations;

namespace SynTrace.Application.DTOs.Requests;

public sealed record LinkRequirementDefectRequest(Guid ExpectedEvidenceId,
    [param: Required, StringLength(64)] string IssueKey, Guid? TestExecutionId = null);
