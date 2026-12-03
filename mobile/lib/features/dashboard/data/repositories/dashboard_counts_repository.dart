import 'package:dio/dio.dart';
import 'package:syntrace/core/cache/cache_session_guard.dart';
import 'package:syntrace/core/permissions/knowledge_permission_policy.dart';
import 'package:syntrace/core/permissions/permission_runtime.dart';
import 'package:syntrace/features/meetings/data/models/knowledge_source_model.dart';
import 'package:syntrace/features/meetings/data/repositories/meeting_notes_repository.dart';
import 'package:syntrace/features/projects/data/models/project_client_model.dart';
import 'package:syntrace/features/projects/data/project_clients_repository.dart';

import '../models/dashboard_models.dart';

/// Bounded, authorized snapshot. Missing access/failure is never a zero count.
class DashboardCountsRepository {
  static const pageSize = 100;
  static const maxPages = 2;
  Future<DashboardCounts> load(
    CacheSessionGuard guard,
    CancelToken? token,
  ) async {
    final access = PermissionRuntime.instance.cubit.state;
    void verify() {
      guard.ensureValid();
      if (token?.isCancelled == true ||
          !identical(access, PermissionRuntime.instance.cubit.state) ||
          access.snapshot == null) {
        throw StateError('Workspace access changed.');
      }
    }

    verify();
    int? clients, active, knowledge;
    var clientsUnavailable = false,
        knowledgeUnavailable = false,
        limited = false;
    Future<void> loadClients() async {
      if (!access.allows('Clients.Read')) return;
      try {
        final list = await ProjectClientsRepository().getClients(
          cancelToken: token,
        );
        verify();
        clients = list.length;
        active = list
            .where((item) => item.status == ClientStatus.active)
            .length;
      } catch (_) {
        verify();
        clientsUnavailable = true;
      }
    }

    Future<void> loadKnowledge() async {
      if (!KnowledgeSourceKind.values.any(
        (kind) => KnowledgePermissionPolicy.canReadKind(kind, access.allows),
      ))
        return;
      try {
        final ids = <String>{};
        final repository = MeetingNotesRepository();
        var skip = 0;
        for (var i = 0; i < maxPages; i++) {
          verify();
          final page = await repository.getSources(skip: skip, take: pageSize);
          verify();
          if (page.length > pageSize)
            throw const FormatException('Invalid knowledge page.');
          for (final source in page) {
            if (KnowledgePermissionPolicy.canReadSource(
              source,
              access.allows,
              isCompanyAdmin: access.isCompanyAdmin,
            ))
              ids.add(source.id);
          }
          skip += page.length;
          if (page.length < pageSize) break;
          if (i == maxPages - 1) limited = true;
        }
        knowledge = ids.length;
      } catch (_) {
        verify();
        knowledgeUnavailable = true;
      }
    }

    await Future.wait([loadClients(), loadKnowledge()]);
    verify();
    return DashboardCounts(
      clients: clients,
      activeClients: active,
      knowledge: knowledge,
      knowledgeLimited: limited,
      clientsUnavailable: clientsUnavailable,
      knowledgeUnavailable: knowledgeUnavailable,
    );
  }
}
