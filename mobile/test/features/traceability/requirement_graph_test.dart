import 'package:flutter_test/flutter_test.dart';
import 'package:syntrace/features/traceability/data/requirement_graph_models.dart';

Map<String, dynamic> payload({String revision = 'a', String node = 'jira-1'}) =>
    {
      'contractVersion': 1,
      'projectId': 'p',
      'requirementId': 'r',
      'evidenceId': 'e',
      'sourceVersion': 1,
      'rootId': 'root',
      'graphRevision': List.filled(64, revision).join(),
      'calculatedAtUtc': '2026-12-07T12:00:00Z',
      'canReadGitHubActivity': true,
      'canReadGitHubCode': false,
      'nodes': [
        {
          'id': 'root',
          'type': 'requirement',
          'label': 'Requirement',
          'data': <String, dynamic>{},
        },
        {
          'id': node,
          'type': 'jira_issue',
          'label': node,
          'data': <String, dynamic>{},
        },
      ],
      'edges': [
        {
          'id': 'edge-$node',
          'source': 'root',
          'target': node,
          'type': 'jira_link',
          'state': 'confirmed',
        },
      ],
      'sections': [
        {
          'section': 'github',
          'state': 'restricted',
          'total': null,
          'offset': 0,
          'limit': 20,
          'nextOffset': null,
          'limited': false,
        },
      ],
    };

void main() {
  test('merges nodes and edges by ID without duplication', () {
    final first = RequirementGraph.fromJson(payload());
    final merged = first.merge(
      RequirementGraph.fromJson(payload(node: 'jira-2')),
    );
    expect(merged.nodes.length, 3);
    expect(merged.edges.length, 2);
    expect(merged.merge(first).edges.length, 2);
  });
  test('rejects changed graph revision', () {
    final first = RequirementGraph.fromJson(payload());
    expect(
      () => first.merge(RequirementGraph.fromJson(payload(revision: 'b'))),
      throwsStateError,
    );
  });
  test('restricted total remains unknown', () {
    final section = RequirementGraph.fromJson(payload()).sections['github']!;
    expect(section.total, isNull);
    expect(section.restricted, isTrue);
    expect(section.canLoadMore, isFalse);
  });
  test('summary and hierarchy edges are never confirmed evidence', () {
    for (final type in ['hierarchy_root', 'parent_of']) {
      final edge = RequirementGraphEdge.fromJson({
        'id': 'e',
        'source': 'a',
        'target': 'b',
        'type': type,
        'state': 'confirmed',
      });
      expect(edge.confirmed, isFalse);
    }
  });
  test('needs review is distinct from confirmed', () {
    final edge = RequirementGraphEdge.fromJson({
      'id': 'e',
      'source': 'a',
      'target': 'b',
      'type': 'jira_link',
      'state': 'needsReview',
    });
    expect(edge.needsReview, isTrue);
    expect(edge.confirmed, isFalse);
  });
}
