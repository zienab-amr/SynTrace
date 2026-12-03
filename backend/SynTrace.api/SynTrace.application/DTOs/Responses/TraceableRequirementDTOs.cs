using SynTrace.Domain.Entities.Knowledge;

namespace SynTrace.Application.DTOs.Responses;

// Evidence identity is bound to a published source version. It is not an
// identity across requirement revisions, and it is not proof of delivery.
public sealed record TraceableRequirementDTO(Guid RequirementId, string ProjectId,
    Guid SourceId, int SourceVersion, KnowledgeSourceKind SourceKind, string SourceTitle,
    string Requirement, string Quote, int QuoteOffset, DateTime SourceCreatedAtUtc,
    DateTimeOffset? MeetingAtUtc, DateTime? ApprovedAtUtc, string? ApprovedByEmployeeId);

public sealed record TraceableRequirementPageDTO(IReadOnlyList<TraceableRequirementDTO> Items,
    int Offset, int Limit, int Total, int? NextOffset);
