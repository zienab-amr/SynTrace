using System.ComponentModel.DataAnnotations;

namespace SynTrace.Application.DTOs.Requests;

public sealed record RequirementDeliveryDecisionRequest(Guid RequestId, Guid ExpectedEvidenceId,
    Guid? ExpectedDecisionId, [param: Required, StringLength(16)] string Decision,
    [param: StringLength(64)] string? ExpectedFingerprint,
    [param: Required, StringLength(2000)] string Note);
