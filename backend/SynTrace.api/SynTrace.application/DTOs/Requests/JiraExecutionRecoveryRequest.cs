using System.ComponentModel.DataAnnotations;

namespace SynTrace.Application.DTOs.Requests;

public sealed class JiraExecutionRecoveryRequest
{
    [Range(2, 21)] public int ExpectedRevision { get; set; }
    // Only a definitely unsent step can be rearmed; never an unknown outcome.
    public bool RearmNotSent { get; set; }
}
