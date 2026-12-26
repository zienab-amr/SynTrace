namespace SynTrace.Application.DTOs.Responses;

// IDs are opaque, stable within the tenant/project graph. Data is type-specific
// authorized metadata; edges preserve each explicit confirmation independently.
public sealed record TraceabilityGraphNodeDTO(string Id, string Type, string Label, object Data);
public sealed record TraceabilityGraphEdgeDTO(string Id, string Source, string Target,
    string Type, string State, Guid? EvidenceId = null, int? SourceVersion = null, object? Data = null);
public sealed record TraceabilityGraphSectionDTO(string Section, string State, int? Total,
    int Offset, int Limit, int? NextOffset, bool Limited);
public sealed record TraceabilityGraphDTO(int ContractVersion, string ProjectId, Guid RequirementId,
    Guid EvidenceId, int SourceVersion, string RootId, string GraphRevision, DateTime CalculatedAtUtc,
    IReadOnlyList<TraceabilityGraphNodeDTO> Nodes, IReadOnlyList<TraceabilityGraphEdgeDTO> Edges,
    IReadOnlyList<TraceabilityGraphSectionDTO> Sections, bool CanReadGitHubActivity, bool CanReadGitHubCode);
