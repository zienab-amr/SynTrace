import 'package:dio/dio.dart';
import 'package:syntrace/core/cache/cache_scope.dart';
import 'package:syntrace/core/cache/cache_session_guard.dart';
import 'package:syntrace/core/network/api_client.dart';
import 'package:syntrace/core/network/models/api_problem_details.dart';
import 'package:syntrace/core/permissions/permission_runtime.dart';
import '../models/task_model.dart';

enum TaskScope { all, mine, bugs }

class TasksFailure implements Exception {
  const TasksFailure(this.message, {this.status, this.code, this.traceId});
  final String message;
  final int? status;
  final String? code;
  final String? traceId;
}

class TasksRepository {
  static bool canRead(bool Function(String) allows, TaskScope scope) =>
      allows('Projects.Read') &&
      allows('Jira.Read') &&
      allows(scope == TaskScope.mine ? 'Tasks.ReadOwn' : 'Tasks.Read');

  static String listPath(TaskScope scope, {String? projectId}) {
    if (projectId != null) {
      if (scope == TaskScope.mine) {
        throw ArgumentError('Personal tasks use the personal endpoint.');
      }
      return '/projects/${Uri.encodeComponent(projectId)}/jira/${scope == TaskScope.bugs ? 'bugs' : 'issues'}';
    }
    return switch (scope) {
      TaskScope.all => '/tasks',
      TaskScope.mine => '/tasks/me',
      TaskScope.bugs => '/bugs',
    };
  }

  Future<Map> _get(
    String path,
    CancelToken token,
    bool Function(bool Function(String)) permitted, {
    Map<String, dynamic>? query,
  }) async {
    final permissions = PermissionRuntime.instance.cubit;
    final access = permissions.state;
    final scope = CacheScope.fromCurrentUser();
    if (scope == null || !permitted(access.allows)) {
      throw const TasksFailure('Task access is restricted.');
    }
    final guard = CacheSessionGuard.capture(scope);
    void verify() {
      guard.ensureValid();
      if (token.isCancelled ||
          !identical(access, permissions.state) ||
          !permitted(access.allows)) {
        throw const TasksFailure('Workspace access changed.');
      }
    }

    verify();
    Response<dynamic> response;
    try {
      response = await ApiClient.instance.get(
        path,
        queryParameters: query,
        cancelToken: token,
      );
    } on DioException catch (error) {
      verify();
      if (error.response == null) {
        throw const TasksFailure('Unable to connect to the server.');
      }
      response = error.response!;
    }
    verify();
    final status = response.statusCode ?? 0;
    if (status != 200) {
      final problem = ApiProblemDetails.fromBody(
        response.data,
        status: status,
        traceHeader: response.headers.value('X-SynTrace-Trace-Id'),
      );
      throw TasksFailure(
        problem.traceId == null
            ? problem.message
            : '${problem.message}\nReference: ${problem.traceId}',
        status: problem.status,
        code: problem.code,
        traceId: problem.traceId,
      );
    }
    if (response.data is! Map) {
      throw const TasksFailure('Invalid task response.');
    }
    return response.data as Map;
  }

  Future<TaskPage> list({
    required TaskScope scope,
    String? projectId,
    int offset = 0,
    String search = '',
    String? status,
    String? priority,
    required CancelToken token,
  }) async {
    return TaskPage.fromJson(
      await _get(
        listPath(scope, projectId: projectId),
        token,
        (allows) => canRead(allows, scope),
        query: {
          'offset': offset,
          'limit': 30,
          if (search.trim().isNotEmpty) 'search': search.trim(),
          if (status?.trim().isNotEmpty == true) 'status': status!.trim(),
          if (priority?.trim().isNotEmpty == true) 'priority': priority!.trim(),
          'sortBy': 'updatedAt',
          'sortDirection': 'desc',
        },
      ),
    );
  }

  Future<TaskModel> detail(String key, CancelToken token) async =>
      TaskModel.fromJson(
        await _get(
          '/tasks/${Uri.encodeComponent(key)}',
          token,
          (allows) =>
              canRead(allows, TaskScope.all) || canRead(allows, TaskScope.mine),
        ),
      );
}
