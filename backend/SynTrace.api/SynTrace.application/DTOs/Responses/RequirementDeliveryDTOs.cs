namespace SynTrace.Application.DTOs.Responses;

public sealed record RequirementDeliveryDecisionDTO(Guid DecisionId, Guid EvidenceId, int SourceVersion,
    int Sequence, string Decision, string Note, DateTime ReviewedAtUtc, string? ReviewedByEmployeeId);

public sealed record RequirementDeliveryDTO(Guid RequirementId, Guid EvidenceId, int SourceVersion,
    string State, string? EvidenceFingerprint, IReadOnlyList<string> Blockers,
    RequirementDeliveryDecisionDTO? LatestDecision, string VerificationType = "manualReviewerAttestation");
