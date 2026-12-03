namespace SynTrace.Application.DTOs.Responses;

public sealed record KnowledgeGraphNodeDTO(string Id, string Type, string Label,
    string? SubLabel, int Connections);
public sealed record KnowledgeGraphEdgeDTO(string SourceId, string TargetId, string Type);
public sealed record KnowledgeGraphDTO(string State, IReadOnlyList<KnowledgeGraphNodeDTO> Nodes,
    IReadOnlyList<KnowledgeGraphEdgeDTO> Edges, bool Limited, string? Reason = null);
