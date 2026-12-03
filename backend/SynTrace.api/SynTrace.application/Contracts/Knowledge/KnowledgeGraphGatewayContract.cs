namespace SynTrace.Application.Contracts.Knowledge;

// Internal /internal/graph/read v1. The AI service must authenticate the internal
// API key and enforce these allowlists BEFORE search, traversal, counts or limits.
// No caller-provided tenant, provider IDs, Cypher, labels or relationship queries.
// The response must echo the request identities and revision. Every node carries
// its own provenance; every relationship joins two returned authorized nodes.
public sealed record KnowledgeGraphScope(
    string CompanyId, string EmployeeId, string PermissionRevision,
    string? SelectedProjectId, string[] ProjectIds, string? JiraConnectionId,
    string? JiraCloudId, string[] JiraProjectKeys, string[] GitHubActivityBindingIds,
    string[] GitHubCodeBindingIds, string[] DocumentationProjectIds,
    string[] RequirementsProjectIds, string[] MeetingProjectIds,
    long KnowledgePublicationRevision);

public sealed record KnowledgeGraphGatewayRequest(int ContractVersion, string ScopeRevision,
    KnowledgeGraphScope Scope, string? Search, string? NodeType, string? RootNodeId,
    int Limit, int Depth);

public sealed record KnowledgeGraphGatewayNode(string Id, string Type, string Label,
    string? SubLabel, string? ProjectId, string? JiraProjectKey, string? BindingId,
    Guid? SourceId, int? SourceVersion);

public sealed record KnowledgeGraphGatewayEdge(string SourceId, string TargetId, string Type);

public sealed record KnowledgeGraphGatewayResponse(int ContractVersion, string CompanyId,
    string EmployeeId, string ScopeRevision, string State, bool Limited,
    KnowledgeGraphGatewayNode[] Nodes, KnowledgeGraphGatewayEdge[] Edges);
