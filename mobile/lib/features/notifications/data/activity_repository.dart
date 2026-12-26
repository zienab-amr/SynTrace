import 'package:dio/dio.dart';
import 'package:syntrace/core/cache/cache_scope.dart';
import 'package:syntrace/core/cache/cache_session_guard.dart';
import 'package:syntrace/core/network/api_client.dart';
import 'package:syntrace/core/permissions/permission_runtime.dart';
import 'models/jira_event_model.dart';

class ActivityRepository {
  Future<ActivityPage?> list(
    String? source,
    int offset,
    CancelToken token,
  ) async {
    final scope = CacheScope.fromCurrentUser();
    final access = PermissionRuntime.instance.cubit;
    if (scope == null) throw StateError('Missing session');
    final guard = CacheSessionGuard.capture(scope);
    bool allows(String provider) => switch (provider) {
      'jira' => access.allows('Tasks.Read'),
      'github' => access.allows('GitHub.ReadActivity'),
      _ => false,
    };
    void check() {
      guard.ensureValid();
      if (token.isCancelled ||
          !access.allows('Projects.Read') ||
          !access.allows('Jira.Read') ||
          access.state.snapshot?.belongsTo(
                companyId: scope.tenantId,
                employeeId: scope.userId,
              ) !=
              true ||
          (source == null
              ? !allows('jira') && !allows('github')
              : !allows(source))) {
        throw StateError('Activity access unavailable');
      }
    }

    check();
    Response response;
    try {
      response = await ApiClient.instance.get(
        '/workspace-activity',
        cancelToken: token,
        queryParameters: {'offset': offset, 'source': ?source},
        options: Options(
          extra: {
            'auth_generation': guard.generation,
            'authorization_epoch': guard.authorizationEpoch,
          },
        ),
      );
    } on DioException catch (e) {
      check();
      if (e.response?.statusCode == 404) return null;
      rethrow;
    }
    check();
    if (response.statusCode == 404) return null;
    if (response.statusCode != 200) throw StateError('Activity unavailable');
    final page = ActivityPage.fromJson(response.data as Map, offset);
    if (page.items.any(
      (item) =>
          !allows(item.source) || (source != null && source != item.source),
    )) {
      throw const FormatException('Unexpected provider');
    }
    return page;
  }
}
