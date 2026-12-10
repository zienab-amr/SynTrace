using System.ComponentModel.DataAnnotations;
using SynTrace.Domain.Entities.Knowledge;

namespace SynTrace.Application.DTOs.Requests;

// Only the trusted AI service may send this envelope. Actor and authorization
// revision must come from the backend's authenticated /ask envelope, never LLM
// output, user text or a frontend-selected identity.
public sealed class AssistantTraceabilityReadRequest
{
    [Required, StringLength(450)] public string CompanyId { get; set; } = "";
    [Required, StringLength(450)] public string EmployeeId { get; set; } = "";
    [Required, StringLength(450)] public string ProjectId { get; set; } = "";
    [Required, StringLength(64, MinimumLength = 64)] public string AuthorizationRevision { get; set; } = "";
    [Required, StringLength(16)] public string Operation { get; set; } = "";
    [StringLength(16)] public string View { get; set; } = "all";
    [StringLength(200)] public string? Search { get; set; }
    public KnowledgeSourceKind? SourceKind { get; set; }
    public Guid? RequirementId { get; set; }
    public Guid? ExpectedEvidenceId { get; set; }
    [StringLength(64, MinimumLength = 64)] public string? ExpectedReadRevision { get; set; }
    [Range(0, int.MaxValue - 100)] public int Offset { get; set; }
    [Range(1, 20)] public int Limit { get; set; } = 10;
}
