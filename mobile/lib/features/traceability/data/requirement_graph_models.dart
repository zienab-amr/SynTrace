typedef GraphData = Map<String, dynamic>;

class RequirementGraphNode {
  const RequirementGraphNode({
    required this.id,
    required this.type,
    required this.label,
    required this.data,
  });

  final String id;
  final String type;
  final String label;
  final GraphData data;

  factory RequirementGraphNode.fromJson(GraphData json) {
    return RequirementGraphNode(
      id: json['id'] as String,
      type: json['type'] as String,
      label: json['label'] as String,
      data: Map.unmodifiable(Map<String, dynamic>.from(json['data'] as Map)),
    );
  }

  bool get isManualEvidence =>
      type == 'test_execution' || type == 'delivery_decision';
}

class RequirementGraphEdge {
  const RequirementGraphEdge({
    required this.id,
    required this.source,
    required this.target,
    required this.type,
    required this.state,
    required this.data,
    this.evidenceId,
    this.sourceVersion,
  });

  final String id;
  final String source;
  final String target;
  final String type;
  final String state;
  final String? evidenceId;
  final int? sourceVersion;
  final GraphData data;

  factory RequirementGraphEdge.fromJson(GraphData json) {
    return RequirementGraphEdge(
      id: json['id'] as String,
      source: json['source'] as String,
      target: json['target'] as String,
      type: json['type'] as String,
      state: json['state'] as String,
      evidenceId: json['evidenceId'] as String?,
      sourceVersion: json['sourceVersion'] as int?,
      data: Map.unmodifiable(
        Map<String, dynamic>.from((json['data'] as Map?) ?? const {}),
      ),
    );
  }

  bool get needsReview => state == 'needsReview';

  bool get summaryOnly =>
      type == 'hierarchy_root' || data['summaryOnly'] == true;

  bool get isHierarchy => type == 'parent_of';

  bool get confirmed => state == 'confirmed' && !summaryOnly && !isHierarchy;
}

class RequirementGraphSection {
  const RequirementGraphSection({
    required this.section,
    required this.state,
    required this.offset,
    required this.limit,
    required this.limited,
    this.total,
    this.nextOffset,
  });

  final String section;
  final String state;
  final int? total;
  final int offset;
  final int limit;
  final int? nextOffset;
  final bool limited;

  factory RequirementGraphSection.fromJson(GraphData json) {
    return RequirementGraphSection(
      section: json['section'] as String,
      state: json['state'] as String,
      total: json['total'] as int?,
      offset: json['offset'] as int,
      limit: json['limit'] as int,
      nextOffset: json['nextOffset'] as int?,
      limited: json['limited'] as bool,
    );
  }

  bool get restricted => state == 'restricted';

  bool get incomplete => state == 'partial' || limited;

  bool get canLoadMore =>
      !restricted &&
      section != 'hierarchy' &&
      nextOffset != null &&
      nextOffset! > offset;
}

class RequirementGraph {
  const RequirementGraph({
    required this.contractVersion,
    required this.projectId,
    required this.requirementId,
    required this.evidenceId,
    required this.sourceVersion,
    required this.rootId,
    required this.graphRevision,
    required this.calculatedAtUtc,
    required this.nodes,
    required this.edges,
    required this.sections,
    required this.canReadGitHubActivity,
    required this.canReadGitHubCode,
  });

  final int contractVersion;
  final String projectId;
  final String requirementId;
  final String evidenceId;
  final int sourceVersion;
  final String rootId;
  final String graphRevision;
  final DateTime calculatedAtUtc;

  final Map<String, RequirementGraphNode> nodes;
  final Map<String, RequirementGraphEdge> edges;
  final Map<String, RequirementGraphSection> sections;

  final bool canReadGitHubActivity;
  final bool canReadGitHubCode;

  factory RequirementGraph.fromJson(GraphData json) {
    if (json['contractVersion'] != 1) {
      throw const FormatException('Unsupported traceability graph contract.');
    }

    final nodes = <String, RequirementGraphNode>{};
    final edges = <String, RequirementGraphEdge>{};
    final sections = <String, RequirementGraphSection>{};

    for (final raw in json['nodes'] as List) {
      final node = RequirementGraphNode.fromJson(
        Map<String, dynamic>.from(raw as Map),
      );
      nodes[node.id] = node;
    }

    for (final raw in json['edges'] as List) {
      final edge = RequirementGraphEdge.fromJson(
        Map<String, dynamic>.from(raw as Map),
      );
      edges[edge.id] = edge;
    }

    for (final raw in json['sections'] as List) {
      final section = RequirementGraphSection.fromJson(
        Map<String, dynamic>.from(raw as Map),
      );
      sections[section.section] = section;
    }

    final rootId = json['rootId'] as String;
    final revision = json['graphRevision'] as String;

    if (nodes[rootId]?.type != 'requirement' ||
        !RegExp(r'^[a-fA-F0-9]{64}$').hasMatch(revision)) {
      throw const FormatException('Invalid graph identity.');
    }

    return RequirementGraph(
      contractVersion: json['contractVersion'] as int,
      projectId: json['projectId'] as String,
      requirementId: json['requirementId'] as String,
      evidenceId: json['evidenceId'] as String,
      sourceVersion: json['sourceVersion'] as int,
      rootId: rootId,
      graphRevision: revision,
      calculatedAtUtc: DateTime.parse(json['calculatedAtUtc'] as String),
      nodes: Map.unmodifiable(nodes),
      edges: Map.unmodifiable(edges),
      sections: Map.unmodifiable(sections),
      canReadGitHubActivity: json['canReadGitHubActivity'] as bool,
      canReadGitHubCode: json['canReadGitHubCode'] as bool,
    );
  }

  RequirementGraph merge(RequirementGraph next) {
    if (projectId != next.projectId ||
        requirementId != next.requirementId ||
        evidenceId != next.evidenceId ||
        sourceVersion != next.sourceVersion ||
        graphRevision != next.graphRevision ||
        rootId != next.rootId ||
        contractVersion != next.contractVersion ||
        canReadGitHubActivity != next.canReadGitHubActivity ||
        canReadGitHubCode != next.canReadGitHubCode) {
      throw StateError('Graph revision or access changed.');
    }

    return RequirementGraph(
      contractVersion: contractVersion,
      projectId: projectId,
      requirementId: requirementId,
      evidenceId: evidenceId,
      sourceVersion: sourceVersion,
      rootId: rootId,
      graphRevision: graphRevision,
      calculatedAtUtc: next.calculatedAtUtc,
      nodes: Map.unmodifiable({...nodes, ...next.nodes}),
      edges: Map.unmodifiable({...edges, ...next.edges}),
      sections: Map.unmodifiable({...sections, ...next.sections}),
      canReadGitHubActivity: canReadGitHubActivity,
      canReadGitHubCode: canReadGitHubCode,
    );
  }
}
