import 'package:dio/dio.dart';
import 'package:syntrace/core/cache/cache_scope.dart';
import 'package:syntrace/core/cache/cache_session_guard.dart';
import 'package:syntrace/core/network/api_client.dart';
import 'package:syntrace/core/network/models/api_problem_details.dart';
import 'package:syntrace/core/permissions/permission_runtime.dart';

class WorkspaceNotification {
  const WorkspaceNotification({
    required this.id,
    required this.eventType,
    required this.title,
    required this.description,
    required this.source,
    required this.isRead,
  });
  final String id, eventType, title, description, source;
  final bool isRead;
  factory WorkspaceNotification.fromJson(Map json) => WorkspaceNotification(
    id: json['id'] as String,
    eventType: json['eventType'] as String,
    title: json['title'] as String,
    description: json['description'] as String,
    source: json['source'] as String,
    isRead: json['isRead'] as bool,
  );
  bool get changesAccess =>
      eventType == 'authorization.roles.changed' ||
      eventType == 'authorization.permissions.changed';
  bool get opensHistory => eventType == 'assistant.completed';
}

class NotificationPage {
  const NotificationPage(this.items, this.nextOffset, this.unreadCount);
  final List<WorkspaceNotification> items;
  final int? nextOffset;
  final int unreadCount;
  factory NotificationPage.fromJson(Map json) => NotificationPage(
    (json['items'] as List)
        .map((e) => WorkspaceNotification.fromJson(e as Map))
        .toList(),
    json['nextOffset'] as int?,
    json['unreadCount'] as int,
  );
}

class NotificationPreferences {
  const NotificationPreferences(
    this.jiraEnabled,
    this.gitHubEnabled,
    this.internalEnabled,
  );
  final bool jiraEnabled, gitHubEnabled, internalEnabled;
  factory NotificationPreferences.fromJson(Map json) => NotificationPreferences(
    json['jiraEnabled'] as bool,
    json['gitHubEnabled'] as bool,
    json['internalEnabled'] as bool,
  );
  Map<String, bool> toJson() => {
    'jiraEnabled': jiraEnabled,
    'gitHubEnabled': gitHubEnabled,
    'internalEnabled': internalEnabled,
  };
}

class NotificationFailure implements Exception {
  const NotificationFailure(this.message, {this.traceId});
  final String message;
  final String? traceId;
}

class NotificationRepository {
  static const path = '/notifications';
  final _api = ApiClient.instance;
  Future<Response<dynamic>> _request(
    Future<Response<dynamic>> Function() send,
  ) async {
    final scope = CacheScope.fromCurrentUser();
    final access = PermissionRuntime.instance.cubit;
    if (scope == null || !access.allows('Notifications.Read')) {
      throw const NotificationFailure('Notification access is restricted.');
    }
    final guard = CacheSessionGuard.capture(scope);
    Response<dynamic> response;
    try {
      response = await send();
    } on DioException catch (e) {
      guard.ensureValid();
      if (e.response == null) {
        throw const NotificationFailure('Unable to connect. Try again.');
      }
      response = e.response!;
    }
    guard.ensureValid();
    if (!access.allows('Notifications.Read')) {
      throw const NotificationFailure('Access changed.');
    }
    final status = response.statusCode ?? 0;
    if (status < 200 || status >= 300) {
      final problem = ApiProblemDetails.fromBody(
        response.data,
        status: status,
        traceHeader: response.headers.value('X-SynTrace-Trace-Id'),
      );
      throw NotificationFailure(problem.message, traceId: problem.traceId);
    }
    return response;
  }

  Future<NotificationPage> list({
    int offset = 0,
    String? source,
    bool? isRead,
  }) async {
    final response = await _request(
      () => _api.get(
        path,
        queryParameters: {
          'offset': offset,
          'limit': 30,
          if (source != null) 'source': source,
          if (isRead != null) 'isRead': isRead,
        },
      ),
    );
    return NotificationPage.fromJson(response.data as Map);
  }

  Future<void> setRead(String id, bool read) async {
    await _request(
      () => _api.put(
        '$path/${Uri.encodeComponent(id)}/read',
        data: {'isRead': read},
      ),
    );
  }

  Future<void> readAll() async {
    await _request(() => _api.post('$path/read-all'));
  }

  Future<NotificationPreferences> preferences() async =>
      NotificationPreferences.fromJson(
        (await _request(() => _api.get('$path/preferences'))).data as Map,
      );
  Future<NotificationPreferences> savePreferences(
    NotificationPreferences value,
  ) async => NotificationPreferences.fromJson(
    (await _request(
          () => _api.put('$path/preferences', data: value.toJson()),
        )).data
        as Map,
  );
}
