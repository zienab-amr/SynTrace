using System.ComponentModel.DataAnnotations;
namespace SynTrace.Application.DTOs.Requests;

public sealed record LinkRequirementJiraRequest(Guid ExpectedEvidenceId,
    [param: Required, StringLength(64)] string IssueKey);
