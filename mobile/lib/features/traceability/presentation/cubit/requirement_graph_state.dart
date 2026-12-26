import '../../data/requirement_graph_models.dart';

enum RequirementGraphStatus {
  initial,
  loading,
  ready,
  expanding,
  restricted,
  failure,
}

class RequirementGraphState {
  const RequirementGraphState({
    this.status = RequirementGraphStatus.initial,
    this.graph,
    this.selectedNodeId,
    this.message,
    this.depth = 2,
    this.hierarchyLimit = 20,
  });

  final RequirementGraphStatus status;
  final RequirementGraph? graph;
  final String? selectedNodeId;
  final String? message;
  final int depth;
  final int hierarchyLimit;

  RequirementGraphNode? get selectedNode => graph?.nodes[selectedNodeId];

  bool get busy =>
      status == RequirementGraphStatus.loading ||
      status == RequirementGraphStatus.expanding;
}
