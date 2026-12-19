import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syntrace/core/cache/cache_session.dart';
import 'package:syntrace/core/models/user_model.dart';
import 'package:syntrace/core/network/api_client.dart';
import 'package:syntrace/core/network/api_endpoints.dart';
import 'package:syntrace/core/permissions/permission_runtime.dart';
import 'package:syntrace/core/services/current_user_service.dart';
import 'package:syntrace/features/settings/data/repositories/jira_repository.dart';

class _SyncAdapter implements HttpClientAdapter {
  List<String> permissions = const ['Jira.Sync'];
  RequestOptions? lastSyncRequest;
  int syncCalls = 0;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    if (options.path.endsWith('/permissions/me')) {
      return ResponseBody.fromString(
        jsonEncode({
          'companyId': 'tenant-1',
          'employeeId': 'user-1',
          'roles': <Object>[],
          'isCompanyAdmin': true,
          'permissions': permissions,
          'revision': List.filled(64, 'b').join(),
        }),
        200,
        headers: {
          Headers.contentTypeHeader: [Headers.jsonContentType],
        },
      );
    }

    syncCalls++;
    lastSyncRequest = options;
    return ResponseBody.fromString(
      jsonEncode({'message': 'Jira sync queued.'}),
      202,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const secureStorageChannel = MethodChannel(
    'plugins.it_nomads.com/flutter_secure_storage',
  );

  late HttpClientAdapter originalAdapter;
  late _SyncAdapter adapter;

  setUp(() async {
    ApiClient.instance.init();
    originalAdapter = ApiClient.instance.dio.httpClientAdapter;
    adapter = _SyncAdapter();
    ApiClient.instance.dio.httpClientAdapter = adapter;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(secureStorageChannel, (call) async {
          if (call.method == 'read') {
            final key = (call.arguments as Map?)?['key'];
            if (key == 'auth_token') return 'test-token';
            if (key == 'tenant_id') return 'tenant-1';
          }
          return null;
        });
    PermissionRuntime.instance.initialize();
    CacheSession.instance.activate();
    CurrentUserService.instance.userNotifier.value = const UserModel(
      id: 'user-1',
      name: 'Test User',
      email: 'user@example.test',
      role: UserRole.admin,
      tenantId: 'tenant-1',
    );
    await PermissionRuntime.instance.refresh();
  });

  tearDown(() {
    ApiClient.instance.dio.httpClientAdapter = originalAdapter;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(secureStorageChannel, null);
    CacheSession.instance.invalidate();
    CurrentUserService.instance.userNotifier.value = null;
  });

  test('startJiraSync posts with allow_retry false and exact flag', () async {
    final repository = JiraRepository();

    final res1 = await repository.startJiraSync();
    expect(res1.statusCode, 202);
    expect(adapter.lastSyncRequest!.method, 'POST');
    expect(adapter.lastSyncRequest!.path, ApiEndpoints.jiraSync);
    expect(adapter.lastSyncRequest!.queryParameters, {
      'reregisterWebhook': false,
    });
    expect(adapter.lastSyncRequest!.extra['allow_retry'], isFalse);

    final res2 = await repository.startJiraSync(reregisterWebhook: true);
    expect(res2.statusCode, 202);
    expect(adapter.lastSyncRequest!.queryParameters, {
      'reregisterWebhook': true,
    });
    expect(adapter.syncCalls, 2);
  });

  test('startJiraSync rejects callers without Jira.Sync permission', () async {
    adapter.permissions = const [];
    await PermissionRuntime.instance.refresh();

    final repository = JiraRepository();
    await expectLater(repository.startJiraSync(), throwsStateError);
    expect(adapter.syncCalls, 0);
  });
}
