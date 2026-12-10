import 'package:dio/dio.dart';
import 'package:syntrace/core/cache/cache_session_guard.dart';
import 'package:syntrace/core/network/api_client.dart';
import 'package:syntrace/core/network/models/api_problem_details.dart';
import 'package:syntrace/core/permissions/permission_snapshot.dart';
import 'workspace_graph_data.dart';

class WorkspaceGraphRepository {
  static const limit = 200;

  Future<WorkspaceGraphData> load(
    PermissionSnapshot access,
    CacheSessionGuard guard,
    CancelToken token, {
    String? search,
    String? nodeId,
  }) async {
    void verify() {
      guard.ensureValid();
      if (token.isCancelled ||
          !access.allows('Projects.Read') ||
          !access.allows('KnowledgeGraph.Read') ||
          !access.belongsTo(
            companyId: guard.scope.tenantId,
            employeeId: guard.scope.userId,
          )) {
        throw StateError('Workspace graph access changed or is restricted.');
      }
    }

    verify();
    Response response;
    try {
      response = await ApiClient.instance.get(
        nodeId == null ? '/knowledge-graph' : '/knowledge-graph/neighbors',
        cancelToken: token,
        queryParameters: {
          'limit': limit,
          'depth': 1,
          if (nodeId != null) 'nodeId': nodeId,
          if (nodeId == null && search != null && search.trim().isNotEmpty)
            'search': search.trim(),
        },
      );
    } on DioException catch (error) {
      verify();
      if (error.response == null) rethrow;
      response = error.response!;
    }
    verify();
    if (response.statusCode == 503) {
      throw StateError('AI knowledge graph is currently unavailable.');
    }
    if (response.statusCode != 200) {
      final problem = ApiProblemDetails.fromBody(
        response.data,
        status: response.statusCode ?? 0,
        traceHeader: response.headers.value('X-SynTrace-Trace-Id'),
      );
      throw StateError(problem.message);
    }
    final data = WorkspaceGraphData.fromGraphResponse(response.data);
    if (nodeId != null && !data.records.any((r) => r.id == nodeId)) {
      throw const FormatException('Graph root missing from response.');
    }
    verify();
    return data;
  }
}
