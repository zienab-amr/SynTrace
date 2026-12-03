import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syntrace/core/cache/cache_session.dart';
import 'package:syntrace/core/models/user_model.dart';
import 'package:syntrace/core/network/api_endpoints.dart';
import 'package:syntrace/core/services/current_user_service.dart';
import 'package:syntrace/features/chat/presentation/cubit/chat_cubit.dart';
import 'package:syntrace/features/chat/presentation/cubit/chat_state.dart';

void main() {
  late Dio dio;
  late ChatCubit cubit;
  late RequestInterceptorHandler? pending;
  late RequestOptions? ask;
  late int status;
  late List<RequestOptions> cancels;
  Future<void> until(bool Function() ready) async {
    for (var i = 0; i < 300; i++) {
      if (ready()) return;
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    fail('Expected request/state did not arrive');
  }

  setUp(() {
    CacheSession.instance.activate();
    CurrentUserService.instance.userNotifier.value = const UserModel(
      id: 'test-user',
      name: 'Test',
      email: 'test@example.invalid',
      role: UserRole.developer,
      tenantId: 'test-tenant',
    );
    pending = null;
    ask = null;
    status = 200;
    cancels = [];
    dio = Dio(BaseOptions(baseUrl: 'https://example.invalid/api'));
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          if (options.path == ApiEndpoints.askAssistant) {
            ask = options;
            pending = handler;
            return;
          }
          if (options.path.endsWith('/cancel')) {
            cancels.add(options);
            handler.resolve(
              Response(
                requestOptions: options,
                statusCode: status,
                data: {
                  'conversationId': 'conversation-1',
                  'messageId': 'saved-1',
                  'clientMessageId': (ask!.data as Map)['clientMessageId'],
                  'status': 'cancelled',
                  'aiCancellationAcknowledged': false,
                },
              ),
            );
            return;
          }
          handler.resolve(Response(requestOptions: options, statusCode: 404));
        },
      ),
    );
    const grants = {'Assistant.Use', 'Projects.Read'};
    cubit = ChatCubit(dio: dio, permissionCheck: grants.contains);
  });
  tearDown(() async {
    await cubit.close();
    dio.close(force: true);
    CacheSession.instance.invalidate();
    CurrentUserService.instance.userNotifier.value = null;
  });
  test(
    'foreground cancellation confirmed before local pending turn stops',
    () async {
      await cubit.loadChat();
      expect(await cubit.sendMessage('Question'), isTrue);
      await until(() => pending != null);
      expect(cubit.canCancelForeground, isTrue);
      final message = await cubit.cancelGeneration();
      expect(message, contains('AI interruption is not confirmed'));
      expect(
        cancels.single.path,
        '/assistant/requests/${(ask!.data as Map)['clientMessageId']}/cancel',
      );
      expect(cancels.single.extra['allow_retry'], isFalse);
      final loaded = cubit.state as ChatLoaded;
      expect(loaded.messages.last.isCancelled, isTrue);
      expect(loaded.isBusy, isFalse);
    },
  );
  test(
    'unconfirmed cancellation leaves the foreground request active',
    () async {
      status = 404;
      await cubit.loadChat();
      await cubit.sendMessage('Question');
      await until(() => pending != null);
      final message = await cubit.cancelGeneration();
      expect(message, contains('not confirmed active'));
      final loaded = cubit.state as ChatLoaded;
      expect(loaded.messages.any((m) => m.isCancelled), isFalse);
      expect(loaded.isSending, isTrue);
      expect(cubit.canCancelForeground, isTrue);
    },
  );
}
