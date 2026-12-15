using System.ComponentModel.DataAnnotations;

namespace SynTrace.Application.DTOs.Requests;

public sealed record LinkRequirementDefectRequest(Guid ExpectedEvidenceId,
    [property: Required, StringLength(64)] string IssueKey, Guid? TestExecutionId = null);
