import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syntrace/core/cache/cache_session.dart';
import 'package:syntrace/core/models/user_model.dart';
import 'package:syntrace/core/network/api_client.dart';
import 'package:syntrace/core/permissions/permission_runtime.dart';
import 'package:syntrace/core/services/current_user_service.dart';
import 'package:syntrace/features/settings/data/models/integration_model.dart';
import 'package:syntrace/features/settings/data/repositories/jira_repository.dart';
import 'package:syntrace/features/settings/presentation/cubit/jira/jira_cubit.dart';
import 'package:syntrace/features/settings/presentation/cubit/jira/jira_state.dart';

class _PermissionsAdapter implements HttpClientAdapter {
  List<String> permissions = const [
    'Jira.ManageCompanyConnection',
    'Jira.Sync',
    'Jira.ConnectPersonal',
  ];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    return ResponseBody.fromString(
      jsonEncode({
        'companyId': 'tenant-1',
        'employeeId': 'user-1',
        'roles': <Object>[],
        'isCompanyAdmin': true,
        'permissions': permissions,
        'revision': List.filled(64, 'c').join(),
      }),
      200,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

class _FakeJiraRepo extends JiraRepository {
  _FakeJiraRepo() : super(apiClient: ApiClient.instance);

  int syncCalls = 0;
  int completeCalls = 0;
  Response Function()? statusResponse;
  Response Function()? pendingResponse;
  Future<Response> Function()? syncHandler;
  Response Function()? completeResponse;
  bool throwOnComplete = false;
  Response Function()? identityResponse;

  @override
  Future<Response> checkJiraStatus() async =>
      statusResponse?.call() ??
      Response(
        requestOptions: RequestOptions(path: '/integrations/jira/sync/status'),
        statusCode: 200,
        data: {
          'site': 'https://acme.atlassian.net',
          'syncStatus': 'Idle',
        },
      );

  @override
  Future<Response> fetchJiraPendingSites(String pendingId) async =>
      pendingResponse?.call() ??
      Response(
        requestOptions: RequestOptions(
          path: '/integrations/jira/pending-company-sites',
        ),
        statusCode: 200,
        data: const [],
      );

  @override
  Future<Response> completeJiraConnection(
    String pendingId,
    String cloudId,
  ) async {
    completeCalls++;
    if (throwOnComplete) {
      throw DioException(
        requestOptions: RequestOptions(
          path: '/integrations/jira/complete-company-connection',
        ),
        type: DioExceptionType.connectionTimeout,
      );
    }
    return completeResponse?.call() ??
        Response(
          requestOptions: RequestOptions(
            path: '/integrations/jira/complete-company-connection',
          ),
          statusCode: 200,
          data: {'message': 'Company Jira connection completed.'},
        );
  }

  @override
  Future<Response> startJiraSync({bool reregisterWebhook = false}) async {
    syncCalls++;
    if (syncHandler != null) return syncHandler!();
    return Response(
      requestOptions: RequestOptions(path: '/integrations/jira/sync'),
      statusCode: 202,
      data: {'message': 'Jira sync queued.'},
    );
  }

  @override
  Future<Response> getEmployeeIdentity() async =>
      identityResponse?.call() ??
      Response(
        requestOptions: RequestOptions(path: '/integrations/identities/me'),
        statusCode: 200,
        data: {
          'employeeId': 'user-1',
          'jira': null,
          'jiraIdentityAmbiguous': false,
        },
      );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const secureStorageChannel = MethodChannel(
    'plugins.it_nomads.com/flutter_secure_storage',
  );
  const connectivityChannel = MethodChannel(
    'dev.fluttercommunity.plus/connectivity',
  );
  late HttpClientAdapter originalAdapter;
  late _PermissionsAdapter permissionsAdapter;

  setUp(() async {
    ApiClient.instance.init();
    originalAdapter = ApiClient.instance.dio.httpClientAdapter;
    permissionsAdapter = _PermissionsAdapter();
    ApiClient.instance.dio.httpClientAdapter = permissionsAdapter;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(secureStorageChannel, (call) async {
          if (call.method == 'read') {
            final key = (call.arguments as Map?)?['key'];
            if (key == 'auth_token') return 'test-token';
            if (key == 'tenant_id') return 'tenant-1';
          }
          return null;
        });
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(connectivityChannel, (call) async {
          if (call.method == 'check') return ['wifi'];
          return null;
        });
    PermissionRuntime.instance.initialize();
    CacheSession.instance.activate();
    CurrentUserService.instance.userNotifier.value = const UserModel(
      id: 'user-1',
      name: 'Admin User',
      email: 'admin@example.test',
      role: UserRole.admin,
      tenantId: 'tenant-1',
    );
    await PermissionRuntime.instance.refresh();
  });

  tearDown(() {
    ApiClient.instance.dio.httpClientAdapter = originalAdapter;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(secureStorageChannel, null);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(connectivityChannel, null);
    CacheSession.instance.invalidate();
    CurrentUserService.instance.userNotifier.value = null;
  });

  test('triggerJiraSync queues on 202 and deduplicates concurrent clicks', () async {
    final repo = _FakeJiraRepo();
    final gate = Completer<Response>();
    repo.syncHandler = () => gate.future;
    final cubit = JiraCubit(repository: repo);
    addTearDown(cubit.close);

    final states = <JiraState>[];
    final sub = cubit.stream.listen(states.add);
    addTearDown(sub.cancel);

    await cubit.loadIntegrations();
    expect(cubit.current.single.status, IntegrationStatus.connected);

    final f1 = cubit.triggerJiraSync();
    final f2 = cubit.triggerJiraSync();
    await Future<void>.delayed(Duration.zero);
    gate.complete(
      Response(
        requestOptions: RequestOptions(path: '/integrations/jira/sync'),
        statusCode: 202,
        data: {'message': 'Jira sync queued.'},
      ),
    );
    await Future.wait([f1, f2]);

    expect(repo.syncCalls, 1);
    expect(states.any((s) => s is JiraSyncQueued), isTrue);
  });

  test('triggerJiraSync surfaces 404, 409, and network failures honestly', () async {
    final repo = _FakeJiraRepo();
    final cubit = JiraCubit(repository: repo);
    addTearDown(cubit.close);
    final states = <JiraState>[];
    final sub = cubit.stream.listen(states.add);
    addTearDown(sub.cancel);

    await cubit.loadIntegrations();

    for (final code in [404, 409]) {
      repo.syncHandler = () async => Response(
        requestOptions: RequestOptions(path: '/integrations/jira/sync'),
        statusCode: code,
        data: {'message': 'Sync rejected ($code)'},
      );
      await cubit.triggerJiraSync();
    }

    repo.syncHandler = () async => throw DioException(
      requestOptions: RequestOptions(path: '/integrations/jira/sync'),
      type: DioExceptionType.connectionError,
    );
    await cubit.triggerJiraSync();

    await Future<void>.delayed(Duration.zero);
    final errors = states.whereType<JiraError>().map((e) => e.message).toList();
    expect(errors.length, 3, reason: 'syncCalls=${repo.syncCalls} errors=$errors states=$states');
    expect(states.whereType<JiraSyncQueued>(), isEmpty);
  });

  test('triggerJiraSync does nothing when disconnected or missing Jira.Sync', () async {
    final repo = _FakeJiraRepo()
      ..statusResponse = () => Response(
        requestOptions: RequestOptions(path: '/integrations/jira/sync/status'),
        statusCode: 404,
        data: {'message': 'Connect Jira first.'},
      );
    final cubit = JiraCubit(repository: repo);
    addTearDown(cubit.close);

    await cubit.loadIntegrations();
    expect(cubit.current.single.status, IntegrationStatus.disconnected);
    await cubit.triggerJiraSync();
    expect(repo.syncCalls, 0);

    permissionsAdapter.permissions = const ['Jira.ManageCompanyConnection'];
    await PermissionRuntime.instance.refresh();
    expect(cubit.canSync, isFalse);
    await cubit.triggerJiraSync();
    expect(repo.syncCalls, 0);
  });

  test('select-site with empty pending sites reports explicit JiraError', () async {
    final repo = _FakeJiraRepo()
      ..pendingResponse = () => Response(
        requestOptions: RequestOptions(
          path: '/integrations/jira/pending-company-sites',
        ),
        statusCode: 200,
        data: const [],
      );
    final cubit = JiraCubit(repository: repo, callbackOnly: true);
    addTearDown(cubit.close);

    await cubit.handleJiraCallback('select-site', 'expired-or-empty-id');
    expect(cubit.state, isA<JiraError>());
  });

  test('interrupted completion never replays the same pendingId', () async {
    final repo = _FakeJiraRepo()..throwOnComplete = true;
    final cubit = JiraCubit(repository: repo, callbackOnly: true);
    addTearDown(cubit.close);

    await cubit.completeJiraConnection('pending-once', 'cloud-1');
    await cubit.completeJiraConnection('pending-once', 'cloud-1');

    expect(repo.completeCalls, 1);
    expect(cubit.state, isA<JiraError>());
  });

  test('completion followed by sync/status 404 reports disconnected, not fake connected', () async {
    final repo = _FakeJiraRepo()
      ..statusResponse = () => Response(
        requestOptions: RequestOptions(path: '/integrations/jira/sync/status'),
        statusCode: 404,
        data: {'message': 'Connect Jira first.'},
      );
    final cubit = JiraCubit(repository: repo, callbackOnly: true);
    addTearDown(cubit.close);

    await cubit.completeJiraConnection('pending-ok', 'cloud-1');
    expect(cubit.current.single.status, IntegrationStatus.disconnected);
  });

  test('personal Jira without company connection stays disconnected safely', () async {
    permissionsAdapter.permissions = const ['Jira.ConnectPersonal'];
    await PermissionRuntime.instance.refresh();
    final repo = _FakeJiraRepo();
    final cubit = JiraCubit(repository: repo, personalOnly: true);
    addTearDown(cubit.close);

    await cubit.loadIntegrations();
    expect(cubit.usesCompanyConnection, isFalse);
    expect(cubit.canSync, isFalse);
    expect(cubit.current.single.status, IntegrationStatus.disconnected);
  });
}
