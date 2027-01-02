import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syntrace/core/cache/cache_authorization_fence.dart';
import 'package:syntrace/core/cache/cache_session.dart';
import 'package:syntrace/core/models/user_model.dart';
import 'package:syntrace/core/network/api_client.dart';
import 'package:syntrace/core/permissions/permission_cubit.dart';
import 'package:syntrace/core/permissions/permission_route_gate.dart';
import 'package:syntrace/core/permissions/permission_runtime.dart';
import 'package:syntrace/core/router/routes.dart';
import 'package:syntrace/core/services/current_user_service.dart';
import 'package:syntrace/features/chat/presentation/cubit/chat_cubit.dart';
import 'package:syntrace/features/chat/presentation/cubit/chat_state.dart';

class _PermissionsAdapter implements HttpClientAdapter {
  List<String> permissions = const [
    'Projects.Read',
    'Assistant.Use',
    'Assistant.ReadHistory',
  ];
  final requests = <String>[];
  final answer = Completer<void>();
  final String revision = List.filled(64, 'a').join();

  @override
  void close({bool force = false}) {}

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    if (options.path.contains('/assistant/')) {
      requests.add(options.method);
      if (options.method == 'POST') await answer.future;
      return ResponseBody.fromString(
        '[]',
        200,
        headers: {
          Headers.contentTypeHeader: [Headers.jsonContentType],
        },
      );
    }
    return ResponseBody.fromString(
      jsonEncode({
        'companyId': 't-1',
        'employeeId': 'u-1',
        'roles': <Object>[],
        'isCompanyManager': false,
        'permissions': permissions,
        'revision': revision,
      }),
      200,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const secureStorageChannel = MethodChannel(
    'plugins.it_nomads.com/flutter_secure_storage',
  );
  const connectivityChannel = MethodChannel(
    'dev.fluttercommunity.plus/connectivity',
  );
  late _PermissionsAdapter adapter;
  late HttpClientAdapter originalAdapter;

  Future<void> initialize() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(secureStorageChannel, (call) async {
          if (call.method == 'read') {
            final key = (call.arguments as Map?)?['key'];
            if (key == 'auth_token') return 'test-token';
            if (key == 'tenant_id') return 't-1';
          }
          return null;
        });
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          connectivityChannel,
          (call) async => ['wifi'],
        );

    adapter = _PermissionsAdapter();
    final api = ApiClient.instance;
    api.init();
    originalAdapter = api.dio.httpClientAdapter;
    api.dio.httpClientAdapter = adapter;

    CurrentUserService.instance.userNotifier.value = const UserModel(
      id: 'u-1',
      name: 'Demo User',
      email: 'demo@syntrace.test',
      tenantId: 't-1',
      role: UserRole.admin,
    );
    CacheSession.instance.activate();
    CacheAuthorizationFence.instance
      ..enable()
      ..reset();
    PermissionRuntime.instance.initialize();
    await PermissionRuntime.instance.refresh();
  }

  tearDown(() {
    ApiClient.instance.dio.httpClientAdapter = originalAdapter;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(secureStorageChannel, null);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(connectivityChannel, null);
    CacheSession.instance.invalidate();
    CurrentUserService.instance.userNotifier.value = null;
  });

  for (final revoked in [false, true]) {
    testWidgets(
      'chat refresh with revoked=$revoked clears old state and gates history',
      (tester) async {
        await tester.runAsync(initialize);
        final chats = <ChatCubit>[];
        final errors = <ChatErrorState>[];
        final runtime = PermissionRuntime.instance;
        await tester.pumpWidget(
          MaterialApp(
            home: BlocProvider<PermissionCubit>.value(
              value: runtime.cubit,
              child: PermissionRouteGate(
                path: AppRoutes.chat,
                builder: (_) => BlocProvider(
                  lazy: false,
                  create: (_) {
                    final chat = ChatCubit(
                      dio: Dio()..httpClientAdapter = adapter,
                    );
                    chats.add(chat);
                    chat.stream.listen((s) {
                      if (s is ChatErrorState) errors.add(s);
                    });
                    return chat;
                  },
                  child: const SizedBox(),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final old = chats.single;
        // Await Dio outside the fake frame clock. Browser response decoding
        // can finish on a separate event even after pumpAndSettle returns.
        await tester.runAsync(old.loadChat);
        expect(old.canSend, isTrue);
        expect(await old.sendMessage('What changed?'), isTrue);
        await tester.pump(const Duration(milliseconds: 1));
        expect(adapter.requests, ['GET', 'POST']);
        if (revoked) adapter.permissions = const ['Projects.Read'];
        await tester.runAsync(() async {
          final refresh = runtime.refresh();
          expect(old.canSend, isFalse);
          await refresh;
        });
        await tester.pumpAndSettle();
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        adapter.answer.complete();
        await tester.pumpAndSettle();
        expect(
          old.isClosed,
          isTrue,
          reason:
              'chats=${chats.length}, status=${runtime.cubit.state.status}, errors=${errors.length}',
        );
        expect(old.canSend, isFalse);
        if (revoked) {
          expect(find.text('Access restricted'), findsOneWidget);
          expect(chats, hasLength(1));
          expect(adapter.requests, ['GET', 'POST']);
        } else {
          expect(chats, hasLength(2));
          await tester.runAsync(chats.last.loadChat);
          expect(chats.last.canSend, isTrue);
          expect(adapter.requests, ['GET', 'POST', 'GET']);
          expect((chats.last.state as ChatLoaded).messages, isEmpty);
          expect(errors, isEmpty);
        }
      },
    );
  }
}
