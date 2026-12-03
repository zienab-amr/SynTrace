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
    this.row,
  );
  final String id, title, subtitle;
  final WorkspaceRecordKind kind;
  final int row;
}

class WorkspaceGraphLink {
  const WorkspaceGraphLink(this.from, this.to, this.label);
  final String from, to, label;
}

class WorkspaceGraphData {
  const WorkspaceGraphData(this.records, this.links, {this.limited = false});
  final List<WorkspaceGraphRecord> records;
  final List<WorkspaceGraphLink> links;
  final bool limited;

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
