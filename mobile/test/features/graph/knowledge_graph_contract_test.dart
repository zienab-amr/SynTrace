import 'package:flutter_test/flutter_test.dart';
import 'package:syntrace/features/graph/data/workspace_graph_data.dart';
import 'package:syntrace/core/permissions/permission_route_policy.dart';
import 'package:syntrace/core/router/routes.dart';

void main() {
  Map<String, dynamic> response() => {
    'state': 'partial',
    'limited': true,
    'nodes': [
      {'id': 'p', 'type': 'project', 'label': 'Project', 'connections': 1},
      {'id': 'j', 'type': 'jira_bug', 'label': 'BUG-1', 'connections': 1},
    ],
    'edges': [
      {'sourceId': 'p', 'targetId': 'j', 'type': 'contains'},
    ],
  };
  test('preserves returned graph identity, topology and partial state', () {
    final graph = WorkspaceGraphData.fromGraphResponse(response());
    expect(graph.partial, isTrue);
    expect(graph.limited, isTrue);
    expect(graph.records.last.nodeType, 'jira_bug');
    expect(graph.links.single.to, 'j');
  });
  test('rejects edges to absent nodes and unavailable responses', () {
    final raw = response();
    raw['edges'] = [
      {'sourceId': 'p', 'targetId': 'hidden', 'type': 'contains'},
    ];
    expect(
      () => WorkspaceGraphData.fromGraphResponse(raw),
      throwsFormatException,
    );
    expect(
      () => WorkspaceGraphData.fromGraphResponse({'state': 'unavailable'}),
      throwsFormatException,
    );
  });
  test('requires both graph and project permissions', () {
    expect(
      PermissionRoutePolicy.canOpen(
        AppRoutes.graph,
        (p) => p == 'Projects.Read',
      ),
      isFalse,
    );
    expect(
      PermissionRoutePolicy.canOpen(
        AppRoutes.graph,
        (p) => p == 'KnowledgeGraph.Read' || p == 'Projects.Read',
      ),
      isTrue,
    );
  });
}
