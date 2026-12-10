using SynTrace.Domain.Entities.Knowledge;

namespace SynTrace.Application.DTOs.Responses;

// Recorded decision is historical metadata, not a verified current delivery verdict.
// Use the requirement delivery endpoint to re-evaluate the evidence fingerprint.
public sealed record RequirementMatrixDecisionDTO(Guid DecisionId, string Decision,
    Guid EvidenceId, int SourceVersion, DateTime ReviewedAtUtc, bool MatchesCurrentRequirementRevision);

public sealed record RequirementMatrixRowDTO(Guid RequirementId, Guid EvidenceId,
    Guid SourceId, int SourceVersion, KnowledgeSourceKind SourceKind, string SourceTitle,
    string Requirement, DateTime? ApprovedAtUtc, RequirementJiraCoverageDTO Jira,
    RequirementGitHubCoverageDTO GitHub, RequirementTestingCoverageDTO Testing,
    string DeliveryEvaluationState, RequirementMatrixDecisionDTO? LatestRecordedDecision);

public sealed record RequirementMatrixPageDTO(string ProjectId, IReadOnlyList<RequirementMatrixRowDTO> Items,
    int Offset, int Limit, int Total, int? NextOffset, DateTime CalculatedAtUtc);
