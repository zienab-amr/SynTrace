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
  late Set<String> grants;
  late int historyReads;
  late int listReads;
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
    grants = {
      'Assistant.Use',
      'Projects.Read',
      'Assistant.ReadHistory',
      'Assistant.DeleteHistory',
    };
    historyReads = 0;
    listReads = 0;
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
            historyReads++;
            reply(options, handler, historyStatus, history);
          } else if (options.path == ApiEndpoints.getConversations) {
            listReads++;
            reply(options, handler, listStatus, sessions);
          } else {
            reply(options, handler, 404, null);
          }
        },
      ),
    );
    cubit = ChatCubit(dio: dio, permissionCheck: grants.contains);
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

  test('ask-only user never requests persisted history', () async {
    grants.remove('Assistant.ReadHistory');
    await cubit.loadChat();
    expect(loaded().sessions, isEmpty);
    expect(cubit.canSend, isTrue);
    expect(listReads, 0);
    expect(historyReads, 0);
    expect(await cubit.deleteConversation(conversation), isFalse);
  });

  test('read-only history user cannot submit assistant requests', () async {
    grants.remove('Projects.Read');
    await openExisting();
    expect(cubit.canSend, isFalse);
    expect(await cubit.sendMessage('Denied'), isFalse);
    expect(asks, isEmpty);
  });

  test(
    '403 discards visible conversation and never replays question',
    () async {
      await openExisting();
      askStatus = 403;
      expect(await cubit.sendMessage('Denied question'), isTrue);
      await until(() => cubit.state is ChatErrorState);
      expect(cubit.canSend, isFalse);
      expect(asks.length, 1);
      expect((cubit.state as ChatErrorState).message, isNotEmpty);
    },
  );

  test(
    'redacted history drops quotes, sources, choices and meeting metadata',
    () async {
      final original = Map<String, dynamic>.of(history.single);
      try {
        history.single['question'] =
            'Content is unavailable under your current permissions.';
        history.single['answer'] =
            'Content is unavailable under your current permissions.';
        history.single['quotedExcerpts'] = ['Restricted quote'];
        history.single['choices'] = ['Restricted choice'];
        history.single['meeting'] = {'sessionId': 'restricted-meeting'};
        await openExisting();
        expect(
          loaded().messages.every(
            (m) =>
                m.quotedExcerpts.isEmpty &&
                m.sources.isEmpty &&
                m.choices.isEmpty &&
                m.meeting == null,
          ),
          isTrue,
        );
        await cubit.editMessage(saved, 'Cannot edit redacted history');
        expect(asks, isEmpty);
      } finally {
        history.single
          ..clear()
          ..addAll(original);
      }
    },
  );

  test('429 explains rate limiting and never auto-resends', () async {
    await openExisting();
    askStatus = 429;
    expect(await cubit.sendMessage('A question'), isTrue);
    await until(
      () =>
          !loaded().isBusy &&
          !cubit.needsHistoryRefresh &&
          loaded().error != null,
    );
    expect(
      loaded().error!.message,
      contains('Two questions are already working'),
    );
    expect(cubit.canSend, isTrue);
    expect(loaded().messages.length, 2);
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

  test(
    'acknowledged working turns are independent and reconcile by persisted ID',
    () async {
      final original = history.map(Map<String, dynamic>.of).toList();
      try {
        await openExisting();
        holdAsks = true;
        expect(await cubit.sendMessage('First deferred question'), isTrue);
        await until(() => pending.length == 1);
        reply(asks[0], pending[0], 202, {
          'conversationId': conversation,
          'messageId': 'deferred-1',
          'status': 'working',
          'correlationId': 'corr-1',
        });
        await until(
          () => loaded().messages.any(
            (m) => m.id == 'ai-deferred-1' && m.isWorking,
          ),
        );
        expect(cubit.canSend, isTrue);
        expect(await cubit.sendMessage('Second deferred question'), isTrue);
        await until(() => pending.length == 2);
        expect((asks[1].data as Map).containsKey('appendToMessageId'), isFalse);
        expect((asks[1].data as Map)['conversationId'], conversation);
        expect(
          (asks[1].data as Map)['clientMessageId'],
          isNot((asks[0].data as Map)['clientMessageId']),
        );
        reply(asks[1], pending[1], 202, {
          'conversationId': conversation,
          'messageId': 'deferred-2',
          'status': 'working',
          'correlationId': 'corr-2',
        });
        await until(
          () => loaded().messages.any(
            (m) => m.id == 'ai-deferred-2' && m.isWorking,
          ),
        );
        history.addAll([
          {
            'id': 'deferred-1',
            'sequenceNumber': 2,
            'createdAt': '2026-11-30T12:01:00Z',
            'status': 'pending',
            'question': 'First deferred question',
            'answer': '',
            'links': <dynamic>[],
          },
          {
            'id': 'deferred-2',
            'sequenceNumber': 3,
            'createdAt': '2026-11-30T12:02:00Z',
            'status': 'answered',
            'question': 'Second deferred question',
            'answer': 'Second answer',
            'links': <dynamic>[],
          },
        ]);
        final readsBeforeHint = historyReads;
        await cubit.handleAssistantAnswerReady([
          {
            'conversationId': 'another-conversation',
            'messageId': 'deferred-2',
            'status': 'answered',
          },
        ]);
        // Events for another conversation and malformed events never trigger a read.
        await cubit.handleAssistantAnswerReady([
          {
            'conversationId': conversation,
            'messageId': '',
            'status': 'answered',
          },
        ]);
        expect(historyReads, readsBeforeHint);
        await cubit.handleAssistantAnswerReady([
          {
            'conversationId': conversation,
            'messageId': 'deferred-2',
            'status': 'answered',
            'answer': 'Untrusted event content',
          },
        ]);
        expect(historyReads, readsBeforeHint + 1);
        expect(
          loaded().messages
              .singleWhere((m) => m.id == 'ai-deferred-1')
              .isWorking,
          isTrue,
        );
        final second = loaded().messages.singleWhere(
          (m) => m.id == 'ai-deferred-2',
        );
        expect(second.content, 'Second answer');
        expect(second.replyToQuestion, 'Second deferred question');
        history[1]['status'] = 'answered';
        history[1]['answer'] = 'First answer';
        await cubit.refreshWorkingAnswers();
        final first = loaded().messages.singleWhere(
          (m) => m.id == 'ai-deferred-1',
        );
        expect(first.content, 'First answer');
        expect(first.replyToQuestion, 'First deferred question');
        expect(
          loaded().messages.indexOf(first),
          lessThan(
            loaded().messages.indexWhere((m) => m.id == 'ai-deferred-2'),
          ),
        );
        expect(asks.length, 2);
      } finally {
        history
          ..clear()
          ..addAll(original);
      }
    },
  );

  test(
    'pending and failed history reopen; retry is an explicit new turn',
    () async {
      final original = history.map(Map<String, dynamic>.of).toList();
      try {
        history.single['status'] = 'pending';
        history.single['answer'] = '';
        await openExisting();
        expect(loaded().messages.last.isWorking, isTrue);
        expect(cubit.canSend, isTrue);
        history.single['status'] = 'failed';
        await cubit.handleAssistantAnswerReady([
          {
            'conversationId': conversation,
            'messageId': saved,
            'status': 'failed',
          },
        ]);
        expect(loaded().messages.last.hasError, isTrue);
        expect(loaded().messages.last.isWorking, isFalse);
        expect(asks, isEmpty);
        holdAsks = true;
        expect(await cubit.retryFailedTurn('ai-$saved'), isTrue);
        await until(() => pending.length == 1);
        expect((asks.single.data as Map)['question'], 'Original question');
        expect(
          (asks.single.data as Map).containsKey('appendToMessageId'),
          isFalse,
        );
        reply(asks.single, pending.single, 409, {'message': 'Conflict'});
        await until(() => cubit.needsHistoryRefresh && !loaded().isBusy);
      } finally {
        history
          ..clear()
          ..addAll(original);
      }
    },
  );

  test(
    'reconnect refreshes the current history without a local working bubble',
    () async {
      await openExisting();
      final reads = historyReads;
      history.add({
        'id': 'other-device',
        'sequenceNumber': 2,
        'createdAt': '2026-11-30T12:01:00Z',
        'status': 'answered',
        'question': 'Question on another device',
        'answer': 'Completed answer',
        'links': <dynamic>[],
      });
      try {
        await cubit.refreshWorkingAnswers(force: true);
        expect(historyReads, reads + 1);
        expect(loaded().messages.last.content, 'Completed answer');
        expect(asks, isEmpty);
      } finally {
        history.removeWhere((row) => row['id'] == 'other-device');
      }
    },
  );

  test(
    'completion hint during an independent POST is drained after acknowledgement',
    () async {
      await openExisting();
      holdAsks = true;
      expect(await cubit.sendMessage('First question'), isTrue);
      await until(() => pending.length == 1);
      reply(asks[0], pending[0], 202, {
        'conversationId': conversation,
        'messageId': 'first-bg',
        'status': 'working',
        'correlationId': 'corr-first',
      });
      await until(() => cubit.canSend && !loaded().isBusy);
      expect(await cubit.sendMessage('Second question'), isTrue);
      await until(() => pending.length == 2);
      final reads = historyReads;
      history.addAll([
        {
          'id': 'first-bg',
          'sequenceNumber': 2,
          'createdAt': '2026-11-30T12:01:00Z',
          'status': 'answered',
          'question': 'First question',
          'answer': 'First completed',
          'links': <dynamic>[],
        },
        {
          'id': 'second-bg',
          'sequenceNumber': 3,
          'createdAt': '2026-11-30T12:02:00Z',
          'status': 'pending',
          'question': 'Second question',
          'answer': '',
          'links': <dynamic>[],
        },
      ]);
      try {
        await cubit.handleAssistantAnswerReady([
          {
            'conversationId': conversation,
            'messageId': 'first-bg',
            'status': 'answered',
          },
        ]);
        expect(historyReads, reads);
        reply(asks[1], pending[1], 202, {
          'conversationId': conversation,
          'messageId': 'second-bg',
          'status': 'working',
          'correlationId': 'corr-second',
        });
        await until(
          () => loaded().messages.any(
            (m) => m.id == 'ai-first-bg' && m.content == 'First completed',
          ),
        );
        expect(
          loaded().messages
              .singleWhere((m) => m.id == 'ai-second-bg')
              .isWorking,
          isTrue,
        );
        expect(asks.length, 2);
      } finally {
        history.removeWhere(
          (row) => ['first-bg', 'second-bg'].contains(row['id']),
        );
      }
    },
  );

  test('stop typing completes the local reveal without another POST', () async {
    await openExisting();
    holdAsks = true;
    expect(await cubit.sendMessage('Question'), isTrue);
    await until(() => pending.length == 1);
    final answer = List.filled(300, 'word').join(' ');
    try {
      history.add({
        'id': 'stop-message',
        'sequenceNumber': 2,
        'createdAt': '2026-11-30T12:01:00Z',
        'status': 'answered',
        'question': 'Question',
        'answer': answer,
        'links': <dynamic>[],
      });
      reply(asks.single, pending.single, 200, {
        'conversationId': conversation,
        'messageId': 'stop-message',
        'status': 'ok',
        'answer': answer,
      });
      await until(() => loaded().isStreaming);
      cubit.stopTyping();
      await until(() => !loaded().isBusy);
      expect(asks.length, 1);
      expect(loaded().messages.last.content, answer);
      expect(loaded().messages.any((m) => m.isStreaming), isFalse);
    } finally {
      history.removeWhere((row) => row['id'] == 'stop-message');
    }
  });
}
