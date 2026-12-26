using System.ComponentModel.DataAnnotations;

namespace SynTrace.Application.DTOs.Requests;

public sealed class JiraExecutionStepRequest
{
    [Range(2, 21)] public int ExpectedRevision { get; set; }
    [Required, StringLength(64, MinimumLength = 64)] public string PlanFingerprint { get; set; } = "";
}
