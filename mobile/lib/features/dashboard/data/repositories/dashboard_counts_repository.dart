import 'package:dio/dio.dart';
import 'package:syntrace/core/cache/cache_session_guard.dart';
import 'package:syntrace/core/permissions/knowledge_permission_policy.dart';
import 'package:syntrace/core/permissions/permission_runtime.dart';
import 'package:syntrace/features/meetings/data/models/knowledge_source_model.dart';
import 'package:syntrace/features/meetings/data/repositories/meeting_notes_repository.dart';

import '../models/dashboard_models.dart';
import 'dashboard_statistics_repository.dart';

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
    final statisticsFuture = DashboardStatisticsRepository().load(guard, token);
    int? knowledge;
    var knowledgeUnavailable = false, limited = false;

    Future<void> loadKnowledge() async {
      if (!KnowledgeSourceKind.values.any(
        (kind) => KnowledgePermissionPolicy.canReadKind(kind, access.allows),
      )) {
        return;
      }
      try {
        final ids = <String>{};
        final repository = MeetingNotesRepository();
        var skip = 0;
        for (var i = 0; i < maxPages; i++) {
          verify();
          final page = await repository.getSources(skip: skip, take: pageSize);
          verify();
          if (page.length > pageSize) {
            throw const FormatException('Invalid knowledge page.');
          }
          for (final source in page) {
            if (KnowledgePermissionPolicy.canReadSource(
              source,
              access.allows,
              isCompanyAdmin: access.isCompanyManager,
            )) {
              ids.add(source.id);
            }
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

    await loadKnowledge();
    final statistics = await statisticsFuture;
    final clients = statistics.metric('clients');
    verify();
    return DashboardCounts(
      statistics: statistics,
      clients: clients.count('total'),
      activeClients: clients.count('active'),
      knowledge: knowledge,
      knowledgeLimited: limited,
      clientsUnavailable: clients.state == 'unavailable',
      knowledgeUnavailable: knowledgeUnavailable,
    );
  }
}
