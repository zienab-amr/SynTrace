import 'package:dio/dio.dart';
import 'package:syntrace/core/cache/cache_scope.dart';
import 'package:syntrace/core/cache/cache_session_guard.dart';
import 'package:syntrace/core/network/api_client.dart';
import 'package:syntrace/core/network/models/api_problem_details.dart';
import 'package:syntrace/core/permissions/permission_runtime.dart';

class TraceabilityPage {
  final List<Map<String, dynamic>> items;
  final int? nextOffset;
  const TraceabilityPage(this.items, this.nextOffset);
  factory TraceabilityPage.fromJson(Map<String, dynamic> json) {
    return TraceabilityPage(
      (json['items'] as List)
          .map((e) => Map<String, dynamic>.from(e as Map))
          .toList(),
      json['nextOffset'] as int?,
    );
  }
}

class TraceabilityFailure implements Exception {
  final String message;
  final int status;
  const TraceabilityFailure(this.message, this.status);
  @override
  String toString() => message;
}

class TraceabilityRepository {
  static const base = '/traceability/requirements';
  static bool canRead(bool Function(String) allows) =>
      allows('Projects.Read') &&
      allows('KnowledgeGraph.Read') &&
      allows('Requirements.ReadApproved');
  static bool canReadJira(bool Function(String) allows) =>
      canRead(allows) && allows('Jira.Read') && allows('Tasks.Read');
  static bool canReadGitHub(bool Function(String) allows) =>
      canRead(allows) &&
      (allows('GitHub.ReadActivity') || allows('GitHub.ReadCode'));
  static bool canEdit(bool Function(String) allows) =>
      canRead(allows) &&
      allows('Requirements.Edit') &&
      allows('Requirements.Approve');
  static bool canEditJira(bool Function(String) allows) =>
      canEdit(allows) && canReadJira(allows);
  static String requirementPath(String id) =>
      '$base/${Uri.encodeComponent(id)}';

  Future<Map<String, dynamic>> request(
    String path,
    String projectId,
    CancelToken token, {
    Map<String, dynamic> query = const {},
    Map<String, dynamic>? body,
    bool delete = false,
    bool Function(bool Function(String)) permitted = canRead,
  }) async {
    final permissions = PermissionRuntime.instance.cubit;
    final access = permissions.state;
    final scope = CacheScope.fromCurrentUser();
    if (scope == null || !permitted(access.allows)) {
      throw const TraceabilityFailure(
        'Traceability access is restricted.',
        403,
      );
    }
    final guard = CacheSessionGuard.capture(scope);
    void verify() {
      guard.ensureValid();
      if (token.isCancelled || !identical(access, permissions.state)) {
        throw const TraceabilityFailure('Workspace access changed.', 403);
      }
    }

    verify();
    final parameters = {...query, 'projectId': projectId};
    Response response;
    try {
      final api = ApiClient.instance;
      response = delete
          ? await api.delete(
              path,
              queryParameters: parameters,
              cancelToken: token,
            )
          : body != null
          ? await api.post(
              path,
              data: body,
              queryParameters: parameters,
              cancelToken: token,
            )
          : await api.get(
              path,
              queryParameters: parameters,
              cancelToken: token,
            );
    } on DioException catch (error) {
      verify();
      if (error.response == null) {
        throw const TraceabilityFailure('Unable to connect to the server.', 0);
      }
      response = error.response!;
    }
    verify();
    final status = response.statusCode ?? 0;
    if (status < 200 || status >= 300) {
      final problem = ApiProblemDetails.fromBody(
        response.data,
        status: status,
        traceHeader: response.headers.value('X-SynTrace-Trace-Id'),
      );
      throw TraceabilityFailure(
        problem.traceId == null
            ? problem.message
            : '${problem.message}\nReference: ${problem.traceId}',
        status,
      );
    }
    if (status == 204) return {};
    return Map<String, dynamic>.from(response.data as Map);
  }
}
