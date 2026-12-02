import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syntrace/core/cache/cache_session.dart';
import 'package:syntrace/core/models/user_model.dart';
import 'package:syntrace/core/network/api_endpoints.dart';
import 'package:syntrace/core/services/current_user_service.dart';
import 'package:syntrace/features/chat/presentation/cubit/chat_cubit.dart';
import 'package:syntrace/features/chat/presentation/cubit/chat_state.dart';

// Local transport fixtures are confined to this test file.
// No live credentials, real backend writes, or production mock data.
void main() {
  const conversation = 'conversation-1';
  const saved = 'saved-message-1';
  final sessions = [
    <String, dynamic>{'id': conversation, 'title': 'Existing chat'},
  ];
  final history = [
    <String, dynamic>{
      'id': saved,
      'sequenceNumber': 1,
      'createdAt': '2026-11-30T12:00:00Z',
      'status': 'answered',
      'question': 'Original question',
      'answer': 'Original answer',
      'links': <dynamic>[],
    },
  ];
  late Dio dio;
  late ChatCubit cubit;
  late List<RequestOptions> asks;
  late int historyStatus;
  late int listStatus;
  late int askStatus;
  late List<RequestInterceptorHandler> pending;
  late bool holdAsks;
  ChatLoaded loaded() => cubit.state as ChatLoaded;

  void reply(
    RequestOptions options,
    RequestInterceptorHandler handler,
    int status,
    Object? data,
  ) {
    handler.resolve(
      Response<dynamic>(
        requestOptions: options,
        statusCode: status,
        data: data,
      ),
    );
  }

  Future<void> until(bool Function() condition) async {
    for (var i = 0; i < 300; i++) {
      if (condition()) return;
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    fail('Expected chat state did not arrive');
  }

  Future<void> openExisting() async {
    await cubit.loadChat();
    await cubit.openSession(loaded().sessions.single);
    expect(loaded().messages.length, 2);
  }

  setUp(() {
    final session = CacheSession.instance;
    session.activate();
    CurrentUserService.instance.userNotifier.value = const UserModel(
      id: 'test-user',
      name: 'Test user',
      email: 'test@example.invalid',
      role: UserRole.developer,
      tenantId: 'test-tenant',
    );
    asks = [];
    pending = [];
    historyStatus = 200;
    listStatus = 200;
    askStatus = 409;
    holdAsks = false;
    dio = Dio(BaseOptions(baseUrl: 'https://example.invalid/api'));
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          if (options.method == 'POST' &&
              options.path == ApiEndpoints.askAssistant) {
            asks.add(options);
            if (holdAsks) {
              pending.add(handler);
              return;
            }
            if (askStatus == 0) {
              handler.reject(
                DioException(
                  requestOptions: options,
                  type: DioExceptionType.connectionError,
                ),
              );
              return;
            }
            reply(options, handler, askStatus, {
              'message': 'Request not confirmed',
            });
          } else if (options.path ==
              ApiEndpoints.getConversationMessages(conversation)) {
            reply(options, handler, historyStatus, history);
          } else if (options.path == ApiEndpoints.getConversations) {
            reply(options, handler, listStatus, sessions);
          } else {
            reply(options, handler, 404, null);
          }
        },
      ),
    );
    cubit = ChatCubit(dio: dio);
  });

  tearDown(() async {
    await cubit.close();
    dio.close(force: true);
    CacheSession.instance.invalidate();
    CurrentUserService.instance.userNotifier.value = null;
  });

  test(
    '409 blocks new sends until successful history refresh without replay',
    () async {
      await openExisting();
      expect(await cubit.sendMessage('Next question'), isTrue);
      await until(() => cubit.needsHistoryRefresh && !loaded().isBusy);
      expect(loaded().error!.message, contains('conversation changed'));
      expect(await cubit.sendMessage('Blocked question'), isFalse);
      expect(asks.single.extra['allow_retry'], isFalse);
      historyStatus = 503;
      final previous = loaded().messages;
      await cubit.retryLastMessage();
      expect(loaded().messages, previous);
      expect(cubit.canSend, isFalse);
      expect(asks.length, 1);
      historyStatus = 200;
      await cubit.retryLastMessage();
      expect(loaded().messages.length, 2);
      expect(cubit.canSend, isTrue);
      expect(asks.length, 1);
    },
  );

  test(
    'failed edit preserves original answered history and uses persisted ID',
    () async {
      await openExisting();
      final previous = loaded().messages;
      await cubit.editMessage(saved, 'Edited question');
      expect(loaded().messages, previous);
      expect(cubit.needsHistoryRefresh, isTrue);
      final data = asks.single.data as Map;
      expect(data['editedMessageId'], saved);
      expect(data['conversationId'], conversation);
      expect(data['clientMessageId'], isNot(saved));
      expect(data.containsKey('appendToMessageId'), isFalse);
      expect(asks.single.extra['allow_retry'], isFalse);
    },
  );

  test('429 explains rate limiting and never auto-resends', () async {
    await openExisting();
    askStatus = 429;
    expect(await cubit.sendMessage('A question'), isTrue);
    await until(() => cubit.needsHistoryRefresh && !loaded().isBusy);
    expect(loaded().error!.message, contains('Too many requests'));
    expect(cubit.canSend, isFalse);
    expect(asks.length, 1);
  });

  test(
    'network failure requires history refresh and never replays POST',
    () async {
      await openExisting();
      askStatus = 0;
      expect(await cubit.sendMessage('Interrupted question'), isTrue);
      await until(() => cubit.needsHistoryRefresh && !loaded().isBusy);
      expect(loaded().error!.message, contains('internet connection'));
      expect(cubit.canSend, isFalse);
      await cubit.retryLastMessage();
      expect(cubit.canSend, isTrue);
      expect(asks.length, 1);
    },
  );

  test(
    'unknown conversation ID refreshes only the list after uncertain send',
    () async {
      await cubit.loadChat();
      expect(await cubit.sendMessage('New chat question'), isTrue);
      await until(() => cubit.needsHistoryRefresh && !loaded().isBusy);
      listStatus = 503;
      await cubit.retryLastMessage();
      expect(loaded().messages.single.content, 'New chat question');
      expect(cubit.canSend, isFalse);
      listStatus = 200;
      await cubit.retryLastMessage();
      expect(loaded().sessions.single.id, conversation);
      expect(loaded().currentSessionId, isNull);
      expect(asks.length, 1);
    },
  );

  test(
    'append reuses the first pending UUID and cancels superseded request',
    () async {
      await cubit.loadChat();
      holdAsks = true;
      expect(await cubit.sendMessage('First question'), isTrue);
      await until(() => pending.length == 1);
      expect(await cubit.sendMessage('Second question'), isTrue);
      await until(() => pending.length == 2);
      final root = asks[0].data as Map;
      final append = asks[1].data as Map;
      expect(root['clientMessageId'], isNotEmpty);
      expect(append['appendToMessageId'], root['clientMessageId']);
      expect(append['clientMessageId'], isNot(root['clientMessageId']));
      expect(asks[0].cancelToken!.isCancelled, isTrue);
      expect(asks[1].extra['allow_retry'], isFalse);
      // Resolve the newest request first. A late original response must not
      // replace the current conversation or trigger another request.
      reply(asks[1], pending[1], 409, {'message': 'Conflict'});
      reply(asks[0], pending[0], 200, {
        'conversationId': 'stale-conversation',
        'messageId': 'stale-message',
        'answer': 'Stale response',
      });
      await until(() => cubit.needsHistoryRefresh && !loaded().isBusy);
      expect(loaded().currentSessionId, isNull);
      expect(
        loaded().messages.any((m) => m.content == 'Stale response'),
        isFalse,
      );
    },
  );
}
