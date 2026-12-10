namespace SynTrace.Application.DTOs.Responses;

public sealed record RequirementJiraHierarchyNodeDTO(string Id, string IssueKey, string? Summary,
    string? IssueType, string? Status, string? StatusCategory, string ParentState,
    string? LinkState);
public sealed record RequirementJiraHierarchyEdgeDTO(string ParentId, string ChildId);
public sealed record RequirementJiraHierarchyDTO(Guid RequirementId, Guid EvidenceId,
    IReadOnlyList<RequirementJiraHierarchyNodeDTO> Nodes, IReadOnlyList<RequirementJiraHierarchyEdgeDTO> Edges,
    bool Limited, string State);
