using System.ComponentModel.DataAnnotations;

namespace SynTrace.Application.DTOs.Requests;

public sealed class JiraExecutionPrepareRequest
{
    [Range(2, 21)] public int ExpectedRevision { get; set; }
}
