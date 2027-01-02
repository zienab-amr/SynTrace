import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:syntrace/core/cache/cache_session.dart';
import 'package:syntrace/core/models/user_model.dart';
import 'package:syntrace/core/network/api_client.dart';
import 'package:syntrace/core/network/api_endpoints.dart';
import 'package:syntrace/core/permissions/permission_runtime.dart';
import 'package:syntrace/core/router/routes.dart';
import 'package:syntrace/core/services/current_user_service.dart';
import 'package:syntrace/features/settings/data/repositories/github_repository.dart';
import 'package:syntrace/features/settings/data/repositories/jira_repository.dart';
import 'package:syntrace/features/settings/presentation/cubit/github/github_cubit.dart';
import 'package:syntrace/features/settings/presentation/cubit/github/github_state.dart';
import 'package:syntrace/features/settings/presentation/cubit/jira/jira_cubit.dart';
import 'package:syntrace/features/settings/presentation/cubit/jira/jira_state.dart';
import 'package:syntrace/features/settings/presentation/screens/github_callback_screen.dart';
import 'package:syntrace/features/settings/presentation/screens/jira_callback_screen.dart';

class _TestHttpAdapter implements HttpClientAdapter {
  List<String> permissions = const [
    'Jira.ManageCompanyConnection',
    'Jira.Sync',
    'Jira.ConnectPersonal',
    'GitHub.ManageCompanyConnection',
    'GitHub.ConnectPersonal',
  ];
  String tenantId = 'tenant-1';
  String employeeId = 'user-1';
  String revision = List.filled(64, 'a').join();
  Completer<void>? holdNextPermissions;
  bool failNextPermissions = false;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    if (options.path.endsWith('/permissions/me')) {
      final gate = holdNextPermissions;
      if (gate != null) {
        holdNextPermissions = null;
        await gate.future;
      }
      if (failNextPermissions) {
        failNextPermissions = false;
        return ResponseBody.fromString('{"message":"denied"}', 500);
      }
      return ResponseBody.fromString(
        jsonEncode({
          'companyId': tenantId,
          'employeeId': employeeId,
          'roles': <Object>[],
          'isCompanyAdmin': true,
          'permissions': permissions,
          'revision': revision,
        }),
        200,
        headers: {
          Headers.contentTypeHeader: [Headers.jsonContentType],
        },
      );
    }
    return ResponseBody.fromString(
      '{}',
      404,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

class _FakeJiraRepository extends JiraRepository {
  _FakeJiraRepository() : super(apiClient: ApiClient.instance);

  int fetchPendingCalls = 0;
  int completeCalls = 0;
  int statusCalls = 0;
  int employeeIdentityCalls = 0;
  Completer<void>? holdPendingSites;
  Completer<void>? holdComplete;
  bool completeShouldFail = false;
  bool companyConnected = false;
  bool employeeConnected = false;

  Future<void> Function()? onPendingSitesBeforeGuardCheck;
  Future<void> Function()? onCompleteBeforeGuardCheck;

  @override
  Future<Response> fetchJiraPendingSites(String pendingId) async {
    fetchPendingCalls++;
    if (holdPendingSites != null) {
      await holdPendingSites!.future;
    }
    if (onPendingSitesBeforeGuardCheck != null) {
      await onPendingSitesBeforeGuardCheck!();
    }
    if (fetchPendingCalls == 1 && onPendingSitesBeforeGuardCheck != null) {
      // Simulate CacheAuthorizationFence rotation caught by repository guard.
      throw StateError('The cache session is no longer active.');
    }
    return Response(
      requestOptions: RequestOptions(path: ApiEndpoints.jiraPendingSites),
      statusCode: 200,
      data: [
        {'id': 'cloud-1', 'name': 'Acme Jira'},
        {'id': 'cloud-2', 'name': 'Beta Jira'},
      ],
    );
  }

  @override
  Future<Response> completeJiraConnection(
    String pendingId,
    String cloudId,
  ) async {
    completeCalls++;
    if (holdComplete != null) {
      await holdComplete!.future;
    }
    if (onCompleteBeforeGuardCheck != null) {
      await onCompleteBeforeGuardCheck!();
      throw StateError('The cache session is no longer active.');
    }
    if (completeShouldFail) {
      throw DioException(
        requestOptions: RequestOptions(
          path: ApiEndpoints.jiraCompleteConnection,
        ),
        response: Response(
          requestOptions: RequestOptions(
            path: ApiEndpoints.jiraCompleteConnection,
          ),
          statusCode: 500,
        ),
        type: DioExceptionType.badResponse,
      );
    }
    companyConnected = true;
    return Response(
      requestOptions: RequestOptions(path: ApiEndpoints.jiraCompleteConnection),
      statusCode: 200,
      data: {'connected': true, 'site': 'Acme Jira'},
    );
  }

  @override
  Future<Response> checkJiraStatus() async {
    statusCalls++;
    if (!companyConnected) {
      return Response(
        requestOptions: RequestOptions(path: ApiEndpoints.jiraSyncStatus),
        statusCode: 404,
        data: {'message': 'Connect Jira first.'},
      );
    }
    return Response(
      requestOptions: RequestOptions(path: ApiEndpoints.jiraSyncStatus),
      statusCode: 200,
      data: {'site': 'Acme Jira', 'status': 'connected'},
    );
  }

  @override
  Future<Response> getEmployeeIdentity() async {
    employeeIdentityCalls++;
    return Response(
      requestOptions: RequestOptions(
        path: ApiEndpoints.myIntegrationIdentities,
      ),
      statusCode: 200,
      data: {
        'employeeId': CurrentUserService.instance.user?.id ?? 'user-1',
        'jira': employeeConnected ? {'accountId': 'acc-1'} : null,
        'jiraIdentityAmbiguous': false,
      },
    );
  }
}

class _FakeGitHubRepository extends GitHubRepository {
  _FakeGitHubRepository() : super(apiClient: ApiClient.instance);

  int fetchPendingCalls = 0;
  int completeCalls = 0;
  int companyStatusCalls = 0;
  int employeeStatusCalls = 0;
  int employeeIdentityCalls = 0;
  Completer<void>? holdPending;
  Completer<void>? holdComplete;
  bool completeShouldFail = false;
  String pendingKind = 'company';
  List<Map<String, dynamic>> installations = const [
    {
      'installationId': 101,
      'accountLogin': 'acme-org',
      'accountType': 'Organization',
      'repositoryCount': 12,
    },
    {
      'installationId': 202,
      'accountLogin': 'beta-org',
      'accountType': 'Organization',
      'repositoryCount': 4,
    },
  ];
  bool companyConnected = false;
  bool employeeConnected = false;

  Future<void> Function()? onPendingBeforeGuardCheck;
  Future<void> Function()? onCompleteBeforeGuardCheck;

  @override
  Future<Response> getGitHubPendingConnection(String completionId) async {
    fetchPendingCalls++;
    if (holdPending != null) {
      await holdPending!.future;
    }
    if (fetchPendingCalls == 1 && onPendingBeforeGuardCheck != null) {
      await onPendingBeforeGuardCheck!();
      throw StateError('The cache session is no longer active.');
    }
    return Response(
      requestOptions: RequestOptions(path: ApiEndpoints.githubPending),
      statusCode: 200,
      data: {
        'kind': pendingKind,
        'githubLogin': 'octocat',
        'installations': pendingKind == 'company' ? installations : <Object>[],
      },
    );
  }

  @override
  Future<Response> completeGitHubConnection(
    String completionId,
    int? installationId,
  ) async {
    completeCalls++;
    if (holdComplete != null) {
      await holdComplete!.future;
    }
    if (onCompleteBeforeGuardCheck != null) {
      await onCompleteBeforeGuardCheck!();
      throw StateError('The cache session is no longer active.');
    }
    if (completeShouldFail) {
      throw DioException(
        requestOptions: RequestOptions(path: ApiEndpoints.githubComplete),
        response: Response(
          requestOptions: RequestOptions(path: ApiEndpoints.githubComplete),
          statusCode: 500,
        ),
        type: DioExceptionType.badResponse,
      );
    }
    if (installationId == null) {
      employeeConnected = true;
    } else {
      companyConnected = true;
    }
    return Response(
      requestOptions: RequestOptions(path: ApiEndpoints.githubComplete),
      statusCode: 200,
      data: {'connected': true},
    );
  }

  @override
  Future<Response> getGitHubCompanyStatus() async {
    companyStatusCalls++;
    return Response(
      requestOptions: RequestOptions(path: ApiEndpoints.githubCompany),
      statusCode: 200,
      data: {
        'connected': companyConnected,
        'accountLogin': companyConnected ? 'acme-org' : null,
        'suspended': false,
      },
    );
  }

  @override
  Future<Response> getEmployeeIdentity() async {
    employeeIdentityCalls++;
    return Response(
      requestOptions: RequestOptions(
        path: ApiEndpoints.myIntegrationIdentities,
      ),
      statusCode: 200,
      data: {
        'employeeId': CurrentUserService.instance.user?.id ?? 'user-1',
        'github': employeeConnected ? {'userId': 99, 'login': 'octocat'} : null,
      },
    );
  }

  @override
  Future<Response> getGitHubEmployeeStatus() async {
    employeeStatusCalls++;
    return Response(
      requestOptions: RequestOptions(path: ApiEndpoints.githubEmployee),
      statusCode: 200,
      data: {
        'employeeId': CurrentUserService.instance.user?.id ?? 'user-1',
        'github': employeeConnected ? {'userId': 99, 'login': 'octocat'} : null,
      },
    );
  }
}

Future<void> pumpFrames(WidgetTester tester, [int count = 40]) async {
  for (var i = 0; i < count; i++) {
    await tester.pump(const Duration(milliseconds: 20));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final adapter = _TestHttpAdapter();

  setUpAll(() {
    ApiClient.instance.init();
    ApiClient.instance.dio.httpClientAdapter = adapter;

    const connectivityStatusChannel = MethodChannel(
      'dev.fluttercommunity.plus/connectivity_status',
    );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(connectivityStatusChannel, (call) async {
          return null;
        });

    const connectivityChannel = MethodChannel(
      'dev.fluttercommunity.plus/connectivity',
    );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(connectivityChannel, (call) async {
          if (call.method == 'check') {
            return ['wifi'];
          }
          return null;
        });

    const secureStorageChannel = MethodChannel(
      'plugins.it_nomads.com/flutter_secure_storage',
    );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(secureStorageChannel, (call) async {
          if (call.method == 'read') {
            final key = (call.arguments as Map?)?['key'];
            if (key == 'auth_token') return 'test-token';
            if (key == 'tenant_id') return adapter.tenantId;
          }
          return null;
        });

    PermissionRuntime.instance.initialize();
  });

  Future<void> signIn({
    String userId = 'user-1',
    String tenantId = 'tenant-1',
    List<String> permissions = const [
      'Jira.ManageCompanyConnection',
      'Jira.Sync',
      'Jira.ConnectPersonal',
      'GitHub.ManageCompanyConnection',
      'GitHub.ConnectPersonal',
    ],
  }) async {
    adapter.employeeId = userId;
    adapter.tenantId = tenantId;
    adapter.permissions = permissions;
    adapter.revision = List.filled(64, 'a').join();
    adapter.holdNextPermissions = null;
    adapter.failNextPermissions = false;

    CacheSession.instance.activate();
    CurrentUserService.instance.userNotifier.value = UserModel(
      id: userId,
      name: 'Test User',
      email: 'user@example.test',
      role: UserRole.admin,
      tenantId: tenantId,
    );
    await PermissionRuntime.instance.refresh();
  }

  tearDown(() {
    CacheSession.instance.invalidate();
    CurrentUserService.instance.userNotifier.value = null;
  });

  Widget buildRouterApp({
    required String initialLocation,
    required Widget Function(BuildContext, GoRouterState) callbackBuilder,
  }) {
    final router = GoRouter(
      initialLocation: initialLocation,
      routes: [
        GoRoute(path: AppRoutes.jiraCallback, builder: callbackBuilder),
        GoRoute(path: AppRoutes.githubCallback, builder: callbackBuilder),
        GoRoute(
          path: AppRoutes.settings,
          builder: (context, state) => Scaffold(
            body: Text('Settings:${state.uri.queryParameters['tab']}'),
          ),
        ),
      ],
    );
    return MaterialApp.router(routerConfig: router);
  }

  group('Jira OAuth callback lifecycle', () {
    testWidgets(
      'company Jira select-site retries pending read once after permission refresh and completes',
      (tester) async {
        await tester.runAsync(() => signIn());
        final repo = _FakeJiraRepository()
          ..holdPendingSites = Completer<void>();

        final cubit = JiraCubit(repository: repo, callbackOnly: true);
        addTearDown(cubit.close);

        await tester.pumpWidget(
          buildRouterApp(
            initialLocation:
                '${AppRoutes.jiraCallback}?status=select-site&pendingId=p-1',
            callbackBuilder: (context, state) => BlocProvider.value(
              value: cubit,
              child: JiraCallbackScreen(
                status: state.uri.queryParameters['status'] ?? '',
                pendingId: state.uri.queryParameters['pendingId'],
              ),
            ),
          ),
        );

        await pumpFrames(tester, 4);
        await tester.runAsync(() => PermissionRuntime.instance.refresh());
        repo.onPendingSitesBeforeGuardCheck = () async {};
        repo.holdPendingSites!.complete();
        repo.holdPendingSites = null;
        await pumpFrames(tester);

        expect(repo.fetchPendingCalls, 2);
        expect(find.text('Select Jira Site'), findsOneWidget);
        expect(find.text('Acme Jira'), findsOneWidget);

        await tester.tap(find.text('Acme Jira'));
        await pumpFrames(tester);

        expect(repo.completeCalls, 1);
        expect(find.text('Settings:integrations'), findsOneWidget);
      },
    );

    testWidgets(
      'permission refresh during selection triggers PermissionDetailBoundary recovery without premature navigation',
      (tester) async {
        await tester.runAsync(() => signIn());
        final repo = _FakeJiraRepository();
        final cubit = JiraCubit(repository: repo, callbackOnly: true);
        addTearDown(cubit.close);

        await tester.pumpWidget(
          buildRouterApp(
            initialLocation:
                '${AppRoutes.jiraCallback}?status=select-site&pendingId=p-2',
            callbackBuilder: (context, state) => BlocProvider.value(
              value: cubit,
              child: JiraCallbackScreen(
                status: state.uri.queryParameters['status'] ?? '',
                pendingId: state.uri.queryParameters['pendingId'],
              ),
            ),
          ),
        );

        await pumpFrames(tester);
        expect(find.text('Select Jira Site'), findsOneWidget);

        await tester.runAsync(() => PermissionRuntime.instance.refresh());
        await pumpFrames(tester);

        expect(
          find.text('Access changed. Close this view and reopen it.'),
          findsOneWidget,
        );
        expect(find.text('Settings:integrations'), findsNothing);

        await tester.tap(find.text('Go back'));
        await pumpFrames(tester);

        expect(find.text('Settings:integrations'), findsNothing);
        expect(find.text('Verify access and reload choices'), findsOneWidget);
        expect(repo.completeCalls, 0);

        await tester.tap(find.text('Verify access and reload choices'));
        await pumpFrames(tester);

        expect(find.text('Select Jira Site'), findsOneWidget);
        expect(repo.completeCalls, 0);
      },
    );

    testWidgets(
      'interrupted Jira completion recovers safely without replaying POST mutation',
      (tester) async {
        await tester.runAsync(() => signIn());
        final repo = _FakeJiraRepository()..holdComplete = Completer<void>();
        final cubit = JiraCubit(repository: repo, callbackOnly: true);
        addTearDown(cubit.close);

        await tester.pumpWidget(
          buildRouterApp(
            initialLocation:
                '${AppRoutes.jiraCallback}?status=select-site&pendingId=p-3',
            callbackBuilder: (context, state) => BlocProvider.value(
              value: cubit,
              child: JiraCallbackScreen(
                status: state.uri.queryParameters['status'] ?? '',
                pendingId: state.uri.queryParameters['pendingId'],
              ),
            ),
          ),
        );

        await pumpFrames(tester);
        await tester.tap(find.text('Acme Jira'));
        await pumpFrames(tester, 4);
        await tester.runAsync(() => PermissionRuntime.instance.refresh());
        repo.onCompleteBeforeGuardCheck = () async {};
        repo.holdComplete!.complete();
        repo.holdComplete = null;
        await pumpFrames(tester);

        expect(repo.completeCalls, 1);
        expect(find.text('Settings:integrations'), findsNothing);
        expect(find.byType(CircularProgressIndicator), findsNothing);
        expect(find.text('Verify access and reload choices'), findsNothing);
        expect(find.text('Return to settings'), findsOneWidget);
      },
    );

    testWidgets(
      'personal Jira callback (status=success) verifies identity and navigates to settings',
      (tester) async {
        await tester.runAsync(
          () => signIn(permissions: const ['Jira.ConnectPersonal']),
        );
        final repo = _FakeJiraRepository()..employeeConnected = true;
        final cubit = JiraCubit(repository: repo, callbackOnly: true);
        addTearDown(cubit.close);

        await tester.pumpWidget(
          buildRouterApp(
            initialLocation: '${AppRoutes.jiraCallback}?status=success',
            callbackBuilder: (context, state) => BlocProvider.value(
              value: cubit,
              child: JiraCallbackScreen(
                status: state.uri.queryParameters['status'] ?? '',
                pendingId: state.uri.queryParameters['pendingId'],
              ),
            ),
          ),
        );

        await pumpFrames(tester);

        expect(repo.employeeIdentityCalls, 1);
        expect(repo.statusCalls, 0);
        expect(find.text('Settings:integrations'), findsOneWidget);
      },
    );

    testWidgets(
      'Jira authorization cancellation displays explicit error without auto-navigating away',
      (tester) async {
        await tester.runAsync(() => signIn());
        final repo = _FakeJiraRepository();
        final cubit = JiraCubit(repository: repo, callbackOnly: true);
        addTearDown(cubit.close);

        await tester.pumpWidget(
          buildRouterApp(
            initialLocation: '${AppRoutes.jiraCallback}?status=cancelled',
            callbackBuilder: (context, state) => BlocProvider.value(
              value: cubit,
              child: JiraCallbackScreen(
                status: state.uri.queryParameters['status'] ?? '',
                pendingId: state.uri.queryParameters['pendingId'],
              ),
            ),
          ),
        );

        await pumpFrames(tester);

        expect(find.text('Settings:integrations'), findsNothing);
        expect(
          find.text('Jira authorization was cancelled or denied.'),
          findsOneWidget,
        );
        expect(cubit.state, isA<JiraError>());
      },
    );

    test(
      'duplicate completeJiraConnection calls do not submit twice',
      () async {
        await signIn();
        final repo = _FakeJiraRepository()..holdComplete = Completer<void>();
        final cubit = JiraCubit(repository: repo, callbackOnly: true);
        addTearDown(cubit.close);

        final first = cubit.completeJiraConnection('p-dup', 'cloud-1');
        await Future<void>.delayed(Duration.zero);
        final second = cubit.completeJiraConnection('p-dup', 'cloud-1');

        repo.holdComplete!.complete();
        await Future.wait([first, second]);

        expect(repo.completeCalls, 1);
      },
    );
  });

  group('GitHub OAuth callback lifecycle', () {
    testWidgets(
      'company GitHub confirm retries pending read once after permission refresh and completes',
      (tester) async {
        await tester.runAsync(() => signIn());
        final repo = _FakeGitHubRepository()..holdPending = Completer<void>();

        final cubit = GitHubCubit(repository: repo, callbackOnly: true);
        addTearDown(cubit.close);

        await tester.pumpWidget(
          buildRouterApp(
            initialLocation:
                '${AppRoutes.githubCallback}?status=confirm&completionId=c-1',
            callbackBuilder: (context, state) => BlocProvider.value(
              value: cubit,
              child: GitHubCallbackScreen(
                status: state.uri.queryParameters['status'] ?? '',
                completionId: state.uri.queryParameters['completionId'],
              ),
            ),
          ),
        );

        await pumpFrames(tester, 4);
        await tester.runAsync(() => PermissionRuntime.instance.refresh());
        repo.onPendingBeforeGuardCheck = () async {};
        repo.holdPending!.complete();
        repo.holdPending = null;
        await pumpFrames(tester);

        expect(repo.fetchPendingCalls, 2);
        expect(find.text('Select GitHub installation'), findsOneWidget);
        expect(find.text('acme-org'), findsOneWidget);

        await tester.tap(find.text('acme-org'));
        await pumpFrames(tester);

        expect(repo.completeCalls, 1);
        expect(find.text('Settings:integrations'), findsOneWidget);
      },
    );

    testWidgets(
      'personal GitHub confirm completes with null installationId and navigates to settings',
      (tester) async {
        await tester.runAsync(
          () => signIn(permissions: const ['GitHub.ConnectPersonal']),
        );
        final repo = _FakeGitHubRepository()
          ..pendingKind = 'employee'
          ..employeeConnected = true;
        final cubit = GitHubCubit(repository: repo, callbackOnly: true);
        addTearDown(cubit.close);

        await tester.pumpWidget(
          buildRouterApp(
            initialLocation:
                '${AppRoutes.githubCallback}?status=confirm&completionId=c-emp',
            callbackBuilder: (context, state) => BlocProvider.value(
              value: cubit,
              child: GitHubCallbackScreen(
                status: state.uri.queryParameters['status'] ?? '',
                completionId: state.uri.queryParameters['completionId'],
              ),
            ),
          ),
        );

        await pumpFrames(tester);

        expect(repo.completeCalls, 1);
        expect(repo.employeeIdentityCalls, 1);
        expect(find.text('Settings:integrations'), findsOneWidget);
      },
    );

    testWidgets(
      'GitHub completion failure shows explicit error without navigating away',
      (tester) async {
        await tester.runAsync(() => signIn());
        final repo = _FakeGitHubRepository()..completeShouldFail = true;
        final cubit = GitHubCubit(repository: repo, callbackOnly: true);
        addTearDown(cubit.close);

        await tester.pumpWidget(
          buildRouterApp(
            initialLocation:
                '${AppRoutes.githubCallback}?status=confirm&completionId=c-fail',
            callbackBuilder: (context, state) => BlocProvider.value(
              value: cubit,
              child: GitHubCallbackScreen(
                status: state.uri.queryParameters['status'] ?? '',
                completionId: state.uri.queryParameters['completionId'],
              ),
            ),
          ),
        );

        await pumpFrames(tester);
        await tester.tap(find.text('acme-org'));
        await pumpFrames(tester);

        expect(find.text('Settings:integrations'), findsNothing);
        expect(find.byType(CircularProgressIndicator), findsNothing);
        expect(cubit.state, isA<GitHubError>());
      },
    );

    testWidgets(
      'permission refresh during GitHub selection triggers PermissionDetailBoundary recovery without premature navigation',
      (tester) async {
        await tester.runAsync(() => signIn());
        final repo = _FakeGitHubRepository();
        final cubit = GitHubCubit(repository: repo, callbackOnly: true);
        addTearDown(cubit.close);

        await tester.pumpWidget(
          buildRouterApp(
            initialLocation:
                '${AppRoutes.githubCallback}?status=confirm&completionId=c-boundary',
            callbackBuilder: (context, state) => BlocProvider.value(
              value: cubit,
              child: GitHubCallbackScreen(
                status: state.uri.queryParameters['status'] ?? '',
                completionId: state.uri.queryParameters['completionId'],
              ),
            ),
          ),
        );

        await pumpFrames(tester);
        expect(find.text('Select GitHub installation'), findsOneWidget);

        await tester.runAsync(() => PermissionRuntime.instance.refresh());
        await pumpFrames(tester);

        expect(
          find.text('Access changed. Close this view and reopen it.'),
          findsOneWidget,
        );
        await tester.tap(find.text('Go back'));
        await pumpFrames(tester);

        expect(find.text('Settings:integrations'), findsNothing);
        expect(find.text('Verify access and reload choices'), findsOneWidget);
        expect(repo.completeCalls, 0);
      },
    );

    testWidgets(
      'interrupted GitHub completion recovers safely without replaying POST mutation',
      (tester) async {
        await tester.runAsync(() => signIn());
        final repo = _FakeGitHubRepository()..holdComplete = Completer<void>();
        final cubit = GitHubCubit(repository: repo, callbackOnly: true);
        addTearDown(cubit.close);

        await tester.pumpWidget(
          buildRouterApp(
            initialLocation:
                '${AppRoutes.githubCallback}?status=confirm&completionId=c-int',
            callbackBuilder: (context, state) => BlocProvider.value(
              value: cubit,
              child: GitHubCallbackScreen(
                status: state.uri.queryParameters['status'] ?? '',
                completionId: state.uri.queryParameters['completionId'],
              ),
            ),
          ),
        );

        await pumpFrames(tester);
        await tester.tap(find.text('acme-org'));
        await pumpFrames(tester, 4);
        await tester.runAsync(() => PermissionRuntime.instance.refresh());
        repo.onCompleteBeforeGuardCheck = () async {};
        repo.holdComplete!.complete();
        repo.holdComplete = null;
        await pumpFrames(tester);

        expect(repo.completeCalls, 1);
        expect(find.text('Settings:integrations'), findsNothing);
        expect(find.byType(CircularProgressIndicator), findsNothing);
        expect(find.text('Verify access and reload choices'), findsNothing);
        expect(find.text('Return to settings'), findsOneWidget);
      },
    );

    testWidgets(
      'GitHub authorization cancellation displays explicit error without auto-navigating away',
      (tester) async {
        await tester.runAsync(() => signIn());
        final repo = _FakeGitHubRepository();
        final cubit = GitHubCubit(repository: repo, callbackOnly: true);
        addTearDown(cubit.close);

        await tester.pumpWidget(
          buildRouterApp(
            initialLocation: '${AppRoutes.githubCallback}?status=cancelled',
            callbackBuilder: (context, state) => BlocProvider.value(
              value: cubit,
              child: GitHubCallbackScreen(
                status: state.uri.queryParameters['status'] ?? '',
                completionId: state.uri.queryParameters['completionId'],
              ),
            ),
          ),
        );

        await pumpFrames(tester);

        expect(find.text('Settings:integrations'), findsNothing);
        expect(
          find.text('GitHub authorization was cancelled or denied.'),
          findsOneWidget,
        );
        expect(cubit.state, isA<GitHubError>());
      },
    );

    test(
      'duplicate completeGitHubConnection calls do not submit twice',
      () async {
        await signIn();
        final repo = _FakeGitHubRepository()..holdComplete = Completer<void>();
        final cubit = GitHubCubit(repository: repo, callbackOnly: true);
        addTearDown(cubit.close);

        final first = cubit.completeGitHubConnection('c-dup', 101);
        await Future<void>.delayed(Duration.zero);
        final second = cubit.completeGitHubConnection('c-dup', 101);

        repo.holdComplete!.complete();
        await Future.wait([first, second]);

        expect(repo.completeCalls, 1);
      },
    );
  });

  group('Session, tenant, and permission revocation safety', () {
    testWidgets(
      'logout or tenant switch during selection prevents completion and blocks reload',
      (tester) async {
        await tester.runAsync(() => signIn());
        final repo = _FakeJiraRepository();
        final cubit = JiraCubit(repository: repo, callbackOnly: true);
        addTearDown(cubit.close);

        await tester.pumpWidget(
          buildRouterApp(
            initialLocation:
                '${AppRoutes.jiraCallback}?status=select-site&pendingId=p-tenant',
            callbackBuilder: (context, state) => BlocProvider.value(
              value: cubit,
              child: JiraCallbackScreen(
                status: state.uri.queryParameters['status'] ?? '',
                pendingId: state.uri.queryParameters['pendingId'],
              ),
            ),
          ),
        );

        await pumpFrames(tester);
        expect(find.text('Select Jira Site'), findsOneWidget);

        // Switch tenant while dialog is open
        await tester.runAsync(() async {
          adapter.tenantId = 'tenant-2';
          CurrentUserService.instance.userNotifier.value = const UserModel(
            id: 'user-1',
            name: 'Test User',
            email: 'user@example.test',
            role: UserRole.admin,
            tenantId: 'tenant-2',
          );
        });
        await pumpFrames(tester);

        expect(
          find.text('Access changed. Close this view and reopen it.'),
          findsOneWidget,
        );
        await tester.tap(find.text('Go back'));
        await pumpFrames(tester);

        expect(repo.completeCalls, 0);
        if (find
            .text('Verify access and reload choices')
            .evaluate()
            .isNotEmpty) {
          await tester.tap(find.text('Verify access and reload choices'));
          await pumpFrames(tester);
        }
        expect(repo.completeCalls, 0);
        expect(find.text('Select Jira Site'), findsNothing);
      },
    );

    testWidgets('permission revocation blocks reload choices cleanly', (
      tester,
    ) async {
      await tester.runAsync(() => signIn());
      final repo = _FakeJiraRepository();
      final cubit = JiraCubit(repository: repo, callbackOnly: true);
      addTearDown(cubit.close);

      await tester.pumpWidget(
        buildRouterApp(
          initialLocation:
              '${AppRoutes.jiraCallback}?status=select-site&pendingId=p-revoke',
          callbackBuilder: (context, state) => BlocProvider.value(
            value: cubit,
            child: JiraCallbackScreen(
              status: state.uri.queryParameters['status'] ?? '',
              pendingId: state.uri.queryParameters['pendingId'],
            ),
          ),
        ),
      );

      await pumpFrames(tester);
      expect(find.text('Select Jira Site'), findsOneWidget);

      adapter.permissions = const [
        'Jira.Sync',
      ]; // Revoke Jira.ManageCompanyConnection
      await tester.runAsync(() => PermissionRuntime.instance.refresh());
      await pumpFrames(tester);

      await tester.tap(find.text('Go back'));
      await pumpFrames(tester);

      await tester.tap(find.text('Verify access and reload choices'));
      await pumpFrames(tester);

      expect(
        find.text('You no longer have permission to connect this provider.'),
        findsOneWidget,
      );
      expect(find.text('Select Jira Site'), findsNothing);
      expect(repo.completeCalls, 0);
    });

    test(
      'company Jira sync/status 404 before connection reports disconnected safely',
      () async {
        await signIn();
        final repo = _FakeJiraRepository()..companyConnected = false;
        final cubit = JiraCubit(repository: repo);
        addTearDown(cubit.close);

        await cubit.loadIntegrations();

        expect(repo.statusCalls, 1);
        expect(cubit.state, isA<JiraLoaded>());
        expect(cubit.current.single.status.name, 'disconnected');
      },
    );
  });
}
