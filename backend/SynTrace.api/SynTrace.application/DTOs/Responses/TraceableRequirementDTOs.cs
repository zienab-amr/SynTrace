using SynTrace.Domain.Entities.Knowledge;

namespace SynTrace.Application.DTOs.Responses;

// RequirementId is stable across explicitly confirmed revisions. EvidenceId
// identifies one immutable evidence item within a source version.
public sealed record TraceableRequirementDTO
{
    public Guid RequirementId { get; init; }
    public Guid EvidenceId { get; init; }
    public required string ProjectId { get; init; }
    public Guid SourceId { get; init; }
    public int SourceVersion { get; init; }
    public KnowledgeSourceKind SourceKind { get; init; }
    public required string SourceTitle { get; init; }
    public required string Requirement { get; init; }
    public required string Quote { get; init; }
    public int QuoteOffset { get; init; }
    public DateTime SourceCreatedAtUtc { get; init; }
    public DateTimeOffset? MeetingAtUtc { get; init; }
    public DateTime? ApprovedAtUtc { get; init; }
    public string? ApprovedByEmployeeId { get; init; }
}

public sealed record TraceableRequirementPageDTO(IReadOnlyList<TraceableRequirementDTO> Items,
    int Offset, int Limit, int Total, int? NextOffset);
