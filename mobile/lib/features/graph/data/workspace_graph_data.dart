import 'package:syntrace/features/meetings/data/models/knowledge_source_model.dart';
import 'package:syntrace/features/projects/data/models/project_api_model.dart';
import 'package:syntrace/features/projects/data/models/project_client_model.dart';

enum WorkspaceRecordKind { client, project, knowledge }

class WorkspaceGraphRecord {
  const WorkspaceGraphRecord(
    this.id,
    this.title,
    this.subtitle,
    this.kind,
    this.row, {
    this.nodeType,
    this.connections,
  });
  final String id, title, subtitle;
  final WorkspaceRecordKind kind;
  final int row;
  final String? nodeType;
  final int? connections;
}

class WorkspaceGraphLink {
  const WorkspaceGraphLink(this.from, this.to, this.label);
  final String from, to, label;
}

class WorkspaceGraphData {
  const WorkspaceGraphData(
    this.records,
    this.links, {
    this.limited = false,
    this.partial = false,
  });
  final List<WorkspaceGraphRecord> records;
  final List<WorkspaceGraphLink> links;
  final bool limited;
  final bool partial;

  factory WorkspaceGraphData.fromGraphResponse(Object? raw) {
    if (raw is! Map ||
        !const ['available', 'partial'].contains(raw['state']) ||
        raw['nodes'] is! List ||
        raw['edges'] is! List ||
        raw['limited'] is! bool) {
      throw const FormatException('Invalid knowledge graph response.');
    }
    const work = {
      'project',
      'jira_project',
      'jira_issue',
      'jira_bug',
      'jira_sprint',
    };
    const integration = {
      'github_repository',
      'github_commit',
      'github_pull_request',
      'github_file',
    };
    const knowledge = {'documentation', 'requirement', 'meeting'};
    const edgeTypes = {
      'contains',
      'belongs_to',
      'assigned_to',
      'parent_of',
      'relates_to',
      'blocks',
      'depends_on',
      'references',
      'implements',
      'changes',
      'includes',
      'maps_to',
      'derived_from',
      'evidence_for',
    };
    final records = <WorkspaceGraphRecord>[];
    final ids = <String>{};
    final rows = <WorkspaceRecordKind, int>{};
    final nodes = raw['nodes'] as List;
    final edges = raw['edges'] as List;
    if (nodes.length > 200 || edges.length > 800) {
      throw const FormatException('Graph exceeds response bounds.');
    }
    for (final node in nodes) {
      if (node is! Map ||
          node['id'] is! String ||
          (node['id'] as String).trim().isEmpty ||
          node['label'] is! String ||
          node['type'] is! String ||
          node['connections'] is! int ||
          (node['connections'] as int) < 0 ||
          (node['subLabel'] != null && node['subLabel'] is! String)) {
        throw const FormatException('Invalid graph node.');
      }
      final id = node['id'] as String;
      final type = node['type'] as String;
      if (!ids.add(id)) throw const FormatException('Duplicate graph node.');
      final kind = work.contains(type)
          ? WorkspaceRecordKind.project
          : integration.contains(type)
          ? WorkspaceRecordKind.client
          : knowledge.contains(type)
          ? WorkspaceRecordKind.knowledge
          : null;
      if (kind == null) throw const FormatException('Unknown graph node type.');
      final row = rows[kind] ?? 0;
      rows[kind] = row + 1;
      records.add(
        WorkspaceGraphRecord(
          id,
          node['label'] as String,
          node['subLabel'] as String? ?? type.replaceAll('_', ' '),
          kind,
          row,
          nodeType: type,
          connections: node['connections'] as int,
        ),
      );
    }
    final links = <WorkspaceGraphLink>[];
    for (final edge in edges) {
      if (edge is! Map ||
          !ids.contains(edge['sourceId']) ||
          !ids.contains(edge['targetId']) ||
          !edgeTypes.contains(edge['type'])) {
        throw const FormatException('Invalid graph edge.');
      }
      links.add(
        WorkspaceGraphLink(
          edge['sourceId'] as String,
          edge['targetId'] as String,
          (edge['type'] as String).replaceAll('_', ' '),
        ),
      );
    }
    return WorkspaceGraphData(
      List.unmodifiable(records),
      List.unmodifiable(links),
      limited: raw['limited'] as bool,
      partial: raw['state'] == 'partial',
    );
  }

  static WorkspaceGraphData build({
    required List<ProjectApiModel> projects,
    required List<ProjectClientModel> clients,
    required List<KnowledgeSourceSummary> sources,
    bool limited = false,
  }) {
    final projectMap = {
      for (final p in projects)
        if (p.id.isNotEmpty) p.id: p,
    };
    final sourceMap = {
      for (final s in sources)
        if (s.id.isNotEmpty) s.id: s,
    };
    final used = <String>{
      ...projectMap.values.map((p) => p.clientId),
      ...sourceMap.values.map((s) => s.clientId),
    };
    final clientMap = {
      for (final c in clients)
        if (c.id.isNotEmpty && used.contains(c.id)) c.id: c,
    };
    final records = <WorkspaceGraphRecord>[];
    final links = <WorkspaceGraphLink>[];
    var row = 0;
    for (final c in clientMap.values) {
      records.add(
        WorkspaceGraphRecord(
          'client:${c.id}',
          c.name,
          c.email ?? 'Client record',
          WorkspaceRecordKind.client,
          row++,
        ),
      );
    }
    row = 0;
    for (final p in projectMap.values) {
      records.add(
        WorkspaceGraphRecord(
          'project:${p.id}',
          p.name,
          clientMap[p.clientId]?.name ?? 'Client not available',
          WorkspaceRecordKind.project,
          row++,
        ),
      );
      if (clientMap.containsKey(p.clientId)) {
        links.add(
          WorkspaceGraphLink(
            'project:${p.id}',
            'client:${p.clientId}',
            'Belongs to client',
          ),
        );
      }
    }
    row = 0;
    for (final s in sourceMap.values) {
      records.add(
        WorkspaceGraphRecord(
          'source:${s.id}',
          s.title,
          '${s.kind.value} · ${s.status.label} · v${s.version}',
          WorkspaceRecordKind.knowledge,
          row++,
        ),
      );
      final projectId = s.projectId;
      if (projectId != null && projectId.isNotEmpty) {
        if (projectMap.containsKey(projectId)) {
          links.add(
            WorkspaceGraphLink(
              'source:${s.id}',
              'project:$projectId',
              'Source for project',
            ),
          );
        }
      } else if (clientMap.containsKey(s.clientId)) {
        links.add(
          WorkspaceGraphLink(
            'source:${s.id}',
            'client:${s.clientId}',
            'Client-level source',
          ),
        );
      }
    }
    return WorkspaceGraphData(
      List.unmodifiable(records),
      List.unmodifiable(links),
      limited: limited,
    );
  }
}
