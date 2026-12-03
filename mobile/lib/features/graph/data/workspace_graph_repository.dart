import 'package:dio/dio.dart';
import 'package:syntrace/core/cache/cache_session_guard.dart';
import 'package:syntrace/core/permissions/knowledge_permission_policy.dart';
import 'package:syntrace/core/permissions/permission_snapshot.dart';
import 'package:syntrace/features/meetings/data/models/knowledge_source_model.dart';
import 'package:syntrace/features/meetings/data/repositories/meeting_notes_repository.dart';
import 'package:syntrace/features/projects/data/models/project_api_model.dart';
import 'package:syntrace/features/projects/data/models/project_client_model.dart';
import 'package:syntrace/features/projects/data/project_clients_repository.dart';
import 'package:syntrace/features/projects/data/projects_repository.dart';
import 'workspace_graph_data.dart';

class WorkspaceGraphRepository {
  static const limit = 200;
  Future<WorkspaceGraphData> load(
    PermissionSnapshot access,
    CacheSessionGuard guard,
    CancelToken token,
  ) async {
    void verify() {
      guard.ensureValid();
      if (token.isCancelled) throw StateError('Graph request cancelled.');
      if (!access.belongsTo(
        companyId: guard.scope.tenantId,
        employeeId: guard.scope.userId,
      )) {
        throw StateError('Workspace access changed.');
      }
    }

    verify();
    final projects = access.allows('Projects.Read')
        ? await ProjectsRepository().getProjects(cancelToken: token)
        : const <ProjectApiModel>[];
    verify();
    final clients = access.allows('Clients.Read')
        ? await ProjectClientsRepository().getClients(cancelToken: token)
        : const <ProjectClientModel>[];
    verify();
    final sources = <KnowledgeSourceSummary>[];
    var limited = projects.length > limit || clients.length > limit;
    if (KnowledgeSourceKind.values.any(
      (kind) => KnowledgePermissionPolicy.canReadKind(kind, access.allows),
    )) {
      final repository = MeetingNotesRepository();
      var skip = 0;
      // Bound requests by raw server page size; never infer a hidden record.
      while (skip < limit) {
        final page = await repository.getSources(skip: skip, take: 100);
        verify();
        sources.addAll(
          page.where(
            (source) => KnowledgePermissionPolicy.canReadSource(
              source,
              access.allows,
              isCompanyAdmin: access.isCompanyAdmin,
            ),
          ),
        );
        skip += page.length;
        if (page.length < 100) break;
        if (skip >= limit) limited = true;
      }
    }
    verify();
    return WorkspaceGraphData.build(
      projects: projects.take(limit).toList(),
      clients: clients.take(limit).toList(),
      sources: sources.take(limit).toList(),
      limited: limited,
    );
  }
}
