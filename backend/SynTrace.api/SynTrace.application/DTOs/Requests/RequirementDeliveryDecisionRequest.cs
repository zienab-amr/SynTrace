using System.ComponentModel.DataAnnotations;

namespace SynTrace.Application.DTOs.Requests;

public sealed record RequirementDeliveryDecisionRequest(Guid RequestId, Guid ExpectedEvidenceId,
    Guid? ExpectedDecisionId, [property: Required, StringLength(16)] string Decision,
    [property: StringLength(64)] string? ExpectedFingerprint,
    [property: Required, StringLength(2000)] string Note);
