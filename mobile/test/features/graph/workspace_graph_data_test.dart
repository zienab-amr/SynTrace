import 'package:flutter_test/flutter_test.dart';
import 'package:syntrace/features/graph/data/workspace_graph_data.dart';
import 'package:syntrace/features/meetings/data/models/knowledge_source_model.dart';
import 'package:syntrace/features/projects/data/models/project_api_model.dart';
import 'package:syntrace/features/projects/data/models/project_client_model.dart';

void main() {
  const client = ProjectClientModel(id: 'c', name: 'Client');
  const project = ProjectApiModel(id: 'p', name: 'Project', clientId: 'c');
  KnowledgeSourceSummary source(String id, String? projectId) =>
      KnowledgeSourceSummary(
        id: id,
        clientId: 'c',
        projectId: projectId,
        kind: KnowledgeSourceKind.documentation,
        title: id,
        version: 1,
        status: KnowledgeSourceStatus.published,
      );
  test('links accessible project and knowledge source using returned IDs', () {
    final graph = WorkspaceGraphData.build(
      projects: [project],
      clients: [client],
      sources: [source('s', 'p')],
    );
    expect(graph.records.length, 3);
    expect(
      graph.links.map((l) => (l.from, l.to)),
      containsAll([('project:p', 'client:c'), ('source:s', 'project:p')]),
    );
  });
  test(
    'never falls back to client when a project-bound source lacks an accessible project',
    () {
      final graph = WorkspaceGraphData.build(
        projects: [],
        clients: [client],
        sources: [source('s', 'hidden')],
      );
      expect(graph.links, isEmpty);
      expect(graph.records.any((r) => r.id == 'project:hidden'), isFalse);
    },
  );
  test(
    'unlinked sources use client relationship only when that client is present',
    () {
      final graph = WorkspaceGraphData.build(
        projects: [],
        clients: [client],
        sources: [source('s', null)],
      );
      expect(graph.links.single.to, 'client:c');
      expect(
        WorkspaceGraphData.build(
          projects: [],
          clients: [],
          sources: [source('s', null)],
        ).links,
        isEmpty,
      );
    },
  );
  test('deduplicates records and excludes unrelated clients', () {
    final graph = WorkspaceGraphData.build(
      projects: [project, project],
      clients: [
        client,
        const ProjectClientModel(id: 'unused', name: 'Other'),
      ],
      sources: [],
      limited: true,
    );
    expect(graph.records.length, 2);
    expect(graph.links.length, 1);
    expect(graph.limited, isTrue);
  });
}
