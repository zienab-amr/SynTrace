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

class _CapturingAdapter implements HttpClientAdapter {
  RequestOptions? lastCompletionRequest;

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
          'permissions': const ['Jira.ManageCompanyConnection', 'Jira.Sync'],
          'revision': List.filled(64, 'a').join(),
        }),
        200,
        headers: {
          Headers.contentTypeHeader: [Headers.jsonContentType],
        },
      );
    }

    lastCompletionRequest = options;
    return ResponseBody.fromString(
      jsonEncode({'message': 'Company Jira connection completed.'}),
      200,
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

  test(
    'completeJiraConnection sends pendingId only in JSON body with allow_retry false',
    () async {
      ApiClient.instance.init();
      final originalAdapter = ApiClient.instance.dio.httpClientAdapter;
      final adapter = _CapturingAdapter();
      ApiClient.instance.dio.httpClientAdapter = adapter;

      const secureStorageChannel = MethodChannel(
        'plugins.it_nomads.com/flutter_secure_storage',
      );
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

      addTearDown(() {
        ApiClient.instance.dio.httpClientAdapter = originalAdapter;
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(secureStorageChannel, null);
        CacheSession.instance.invalidate();
        CurrentUserService.instance.userNotifier.value = null;
      });

      CacheSession.instance.activate();
      CurrentUserService.instance.userNotifier.value = const UserModel(
        id: 'user-1',
        name: 'Test User',
        email: 'user@example.test',
        role: UserRole.admin,
        tenantId: 'tenant-1',
      );
      await PermissionRuntime.instance.refresh();
      expect(
        PermissionRuntime.instance.cubit.allows('Jira.ManageCompanyConnection'),
        isTrue,
        reason: 'snapshot=${PermissionRuntime.instance.cubit.state.snapshot}',
      );

      final repository = JiraRepository();
      final response = await repository.completeJiraConnection(
        'secret-pending-token-123',
        'cloud-id-456',
      );

      expect(response.statusCode, 200);
      final req = adapter.lastCompletionRequest;
      expect(req, isNotNull);
      expect(req!.method, 'POST');
      expect(req.path, ApiEndpoints.jiraCompleteConnection);
      expect(req.queryParameters, isEmpty);
      expect(req.extra['allow_retry'], isFalse);
      expect(req.data, {
        'pendingId': 'secret-pending-token-123',
        'cloudId': 'cloud-id-456',
      });
    },
  );
}
