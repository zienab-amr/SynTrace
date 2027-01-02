import '../../data/models/assistant_cancellation.dart';
import 'dart:async';
import '../../data/services/assistant_sse.dart';
import 'package:syntrace/core/cache/cache_session.dart';
import 'package:syntrace/core/network/models/api_problem_details.dart';

import 'package:syntrace/core/realtime/signalr_client.dart';
import 'package:syntrace/core/realtime/signalr_config.dart';
import 'package:syntrace/core/realtime/signalr_connection_state.dart';
import 'package:syntrace/core/permissions/assistant_permission_policy.dart';
import 'package:syntrace/core/permissions/permission_runtime.dart';
import 'package:syntrace/core/permissions/permission_state.dart';

import '../utils/chat_composer_policy.dart';

import 'package:dio/dio.dart';
import 'package:syntrace/core/cache/cache_scope.dart';
import 'package:syntrace/core/cache/cache_session_guard.dart';
import 'package:syntrace/core/services/current_user_service.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:syntrace/core/network/api_client.dart';
import 'package:syntrace/core/network/api_endpoints.dart';
import 'package:syntrace/features/chat/data/models/chat_error.dart';
import 'package:syntrace/features/chat/data/models/chat_message.dart';
import 'package:syntrace/features/chat/data/models/chat_session.dart';
import 'package:syntrace/features/chat/data/models/chat_source_model.dart';

import 'chat_state.dart';

import 'package:uuid/uuid.dart';

class ChatCubit extends Cubit<ChatState> {
  ChatCubit({
    Dio? dio,
    bool Function(String)? permissionCheck,
    this._enableStreaming = const bool.fromEnvironment('ASSISTANT_STREAMING'),
  }) : _injectedDio = dio,
       _permissionCheck =
           permissionCheck ?? PermissionRuntime.instance.cubit.allows,
       super(const ChatInitial()) {
    final scope = CacheScope.fromCurrentUser();
    if (scope != null) {
      try {
        _guard = CacheSessionGuard.capture(scope);
      } catch (_) {}
    }
    _session.userNotifier.addListener(_onSessionChanged);
    if (permissionCheck == null) {
      _permissionSubscription = PermissionRuntime.instance.cubit.stream.listen((
        access,
      ) {
        if (isClosed) return;
        final allowed = AssistantPermissionPolicy.canOpen(access.allows);
        if (_sessionValid && allowed) return;

        _invalidatePendingRequests();
        unawaited(_closeAssistantRealtime());
        _conversationId = null;

        // PermissionRouteGate replaces this cubit on every resource epoch,
        // even with unchanged grants. Only the new route may reload history.
        if (access.status == PermissionStatus.loading || allowed) {
          emit(const ChatLoading());
        } else if (access.status == PermissionStatus.unavailable) {
          emit(const ChatErrorState('Could not verify assistant access.'));
        } else {
          emit(const ChatErrorState('Assistant access is restricted.'));
        }
      });
    }
  }

  StreamSubscription<PermissionState>? _permissionSubscription;
  final Dio? _injectedDio;
  final bool _enableStreaming;
  bool _receivingLiveStream = false;
  final bool Function(String) _permissionCheck;
  bool get canUseAssistant =>
      _sessionValid && AssistantPermissionPolicy.canAsk(_permissionCheck);
  bool get canReadHistory =>
      _sessionValid &&
      AssistantPermissionPolicy.canReadHistory(_permissionCheck);
  bool get canDeleteHistory =>
      _sessionValid &&
      AssistantPermissionPolicy.canDeleteHistory(_permissionCheck);
  Dio get _http => _injectedDio ?? ApiClient.instance.dio;

  final _session = CurrentUserService.instance;
  CacheSessionGuard? _guard;
  bool _appendWaiting = false;
  bool _deletingConversation = false;
  bool _needsHistoryRefresh = false;
  bool get needsHistoryRefresh => _needsHistoryRefresh;
  bool get _sessionValid => !isClosed && _guard?.isValid == true;
  bool _isCurrent(int generation) =>
      _sessionValid &&
      generation == _generation &&
      AssistantPermissionPolicy.canOpen(_permissionCheck);
  bool get canSend =>
      _sessionValid &&
      AssistantPermissionPolicy.canAsk(
        _permissionCheck,
        existing: _currentConversationId != null || _isTurnActive,
      ) &&
      !_appendWaiting &&
      !_receivingLiveStream &&
      !_cancellationInFlight &&
      !_needsHistoryRefresh &&
      state is ChatLoaded &&
      !(state as ChatLoaded).isStreaming &&
      (!(state as ChatLoaded).isSending || _isTurnActive);

  void _onSessionChanged() {
    if (isClosed) return;
    final guard = _guard;
    if (guard != null &&
        CacheSession.instance.isValid(
          scope: guard.scope,
          generation: guard.generation,
        )) {
      return;
    }
    _invalidatePendingRequests();
    unawaited(_closeAssistantRealtime());
    _currentConversationId = null;
    emit(const ChatErrorState('Your session has changed. Reopen the chat.'));
  }

  Options _requestOptions({bool mutation = false}) => Options(
    extra: {
      'auth_generation': _guard!.generation,
      if (mutation) 'allow_retry': false,
    },
    receiveTimeout: mutation ? const Duration(seconds: 110) : null,
  );

  void _requireStatus(Response response, int expected) {
    if (response.statusCode != expected) {
      throw DioException(
        requestOptions: response.requestOptions,
        response: response,
        type: DioExceptionType.badResponse,
      );
    }
  }

  bool _validInput(String text, List<String> quotes) =>
      text.trim().isNotEmpty &&
      text.trim().length <= 2000 &&
      quotes.length <= 5 &&
      quotes.every((q) => q.trim().isNotEmpty && q.trim().length <= 1000) &&
      quotes.fold<int>(0, (sum, q) => sum + q.trim().length) <= 4000;

  void _invalidInput() => _emitError(ChatErrorType.badRequest);

  final Uuid _uuid = const Uuid();

  String? _lastFailedMessage;
  // Only an opaque selection is retained across route-gate recreation.
  // Never retain messages, and never reuse a selection across auth sessions.
  static CacheSessionGuard? _selectionOwner;
  static String? _selection;
  String? _conversationId;
  String? get _currentConversationId => _conversationId;
  set _currentConversationId(String? value) {
    _conversationId = value;
    if (_injectedDio == null && _sessionValid) {
      _selectionOwner = _guard;
      _selection = value;
    }
  }

  String? _recoverSelection() {
    final owner = _selectionOwner;
    final guard = _guard;
    if (_injectedDio != null || owner == null || guard == null ||
        owner.scope != guard.scope || owner.generation != guard.generation) {
      return null;
    }
    return _selection;
  }
  CancelToken? _cancelToken;
  DateTime? _requestStartedAt;
  String? _firstClientMessageId;
  List<String> _turnQuotes = [];
  bool _isTurnActive = false;
  int _generation = 0;
  int _conversationVersion = 0;
  SignalRClient? _assistantRealtime;
  StreamSubscription<SignalRConnectionState>? _assistantRealtimeStates;
  Timer? _workingTimer;

  // The authenticated project-status hub automatically joins the employee's
  // assistant group. Completion notifications are hints, not answer content.
  void _ensureAssistantRealtime() {
    if (_injectedDio != null || !canReadHistory) return;
    final client = _assistantRealtime ??= SignalRClient(
      url: SignalRConfig.projectStatusUrl,
    );
    if (_assistantRealtimeStates == null) {
      client.on('assistantAnswerReady', (arguments) {
        unawaited(handleAssistantAnswerReady(arguments));
      });
      _assistantRealtimeStates = client.states.listen((connection) {
        if (connection == SignalRConnectionState.connected && canReadHistory) {
          unawaited(refreshWorkingAnswers(force: true));
        }
      });
    }
    if (client.state == SignalRConnectionState.disconnected ||
        client.state == SignalRConnectionState.failed) {
      unawaited(_connectAssistantRealtime(client));
    }
  }

  Future<void> _connectAssistantRealtime(SignalRClient client) async {
    try {
      await client.connect();
    } catch (_) {
      // The protected history polling fallback remains active.
    }
  }

  Future<void> _closeAssistantRealtime() async {
    final client = _assistantRealtime;
    final subscription = _assistantRealtimeStates;
    _assistantRealtime = null;
    _assistantRealtimeStates = null;
    await subscription?.cancel();
    try {
      await client?.dispose();
    } catch (_) {
      // Closing a failed transport must not block logout or Cubit disposal.
    }
  }

  Future<void> handleAssistantAnswerReady(List<Object?>? arguments) async {
    if (!canReadHistory ||
        arguments == null ||
        arguments.length != 1 ||
        arguments.single is! Map) {
      return;
    }
    final event = arguments.single as Map;
    final conversationId = event['conversationId'];
    final messageId = event['messageId'];
    final status = event['status'];
    final current = state;
    if (conversationId is! String ||
        messageId is! String ||
        messageId.isEmpty ||
        conversationId != _currentConversationId ||
        (status != 'answered' && status != 'failed' && status != 'cancelled') ||
        current is! ChatLoaded) {
      return;
    }
    // An event may arrive before the HTTP acknowledgement, or from another
    // device using this conversation. Never trust answer content in the event.
    await refreshWorkingAnswers(force: true);
  }

  bool _workingReadInFlight = false;
  bool _historyRefreshRequested = false;
  String? _stopRevealFor;

  bool _workingStatus(String status) =>
      status.toLowerCase() == 'working' || status.toLowerCase() == 'pending';

  String _workingCopy(String question) => RegExp(r'[؀-ۿ]').hasMatch(question)
      ? 'بشتغل على السؤال ده، هبعتلك الإجابة أول ما تجهز…'
      : 'Working on this question. I’ll send the answer as soon as it’s ready…';

  String _failedCopy(String question) => RegExp(r'[؀-ۿ]').hasMatch(question)
      ? 'معرفتش أكمل السؤال ده، ممكن تعيده؟'
      : 'I couldn’t complete this question. Would you like to retry?';

  // Read-only reconciliation: SignalR hints and polling share the same guarded path.
  void _scheduleWorkingRefresh() {
    _workingTimer?.cancel();
    _workingTimer = null;
    final current = state;
    if (!canReadHistory ||
        current is! ChatLoaded ||
        _currentConversationId == null ||
        _needsHistoryRefresh) {
      return;
    }
    _ensureAssistantRealtime();
    if (!_historyRefreshRequested &&
        !current.messages.any((m) => m.isWorking)) {
      return;
    }
    // A queued notification is drained quickly once a foreground send is idle.
    final delay =
        _historyRefreshRequested && !current.isBusy && !_workingReadInFlight
        ? const Duration(milliseconds: 100)
        : const Duration(seconds: 5);
    _workingTimer = Timer(delay, () async {
      await refreshWorkingAnswers();
      if (!isClosed) _scheduleWorkingRefresh();
    });
  }

  Future<void> refreshWorkingAnswers({bool force = false}) async {
    final current = state;
    final id = _currentConversationId;
    if (!canReadHistory || id == null || current is! ChatLoaded) return;
    if (force) _historyRefreshRequested = true;
    if (_needsHistoryRefresh) return;
    if (!_historyRefreshRequested &&
        !current.messages.any((m) => m.isWorking)) {
      return;
    }
    if (current.isBusy || _workingReadInFlight) {
      if (_historyRefreshRequested) _scheduleWorkingRefresh();
      return;
    }
    final generation = _generation;
    final conversationVersion = _conversationVersion;
    _historyRefreshRequested = false;
    _workingReadInFlight = true;
    try {
      final response = await _http.get(
        ApiEndpoints.getConversationMessages(id),
        options: _requestOptions(),
      );
      if (!_isCurrent(generation) ||
          !canReadHistory ||
          _currentConversationId != id ||
          state is! ChatLoaded ||
          (state as ChatLoaded).isBusy) {
        // A newer send invalidated the read, but not necessarily its completion
        // hint. Queue another read only for the same authenticated conversation.
        if (canReadHistory &&
            _currentConversationId == id &&
            _conversationVersion == conversationVersion &&
            state is ChatLoaded) {
          _historyRefreshRequested = true;
        }
        return;
      }
      _requireStatus(response, 200);
      final refreshed = _parseHistory(response.data as List);
      final latest = state as ChatLoaded;
      if (refreshed.length != latest.messages.length ||
          !refreshed.asMap().entries.every(
            (e) => e.value == latest.messages[e.key],
          )) {
        emit(latest.copyWith(messages: refreshed));
      }
    } on DioException catch (e) {
      if (!_isCurrent(generation) ||
          !canReadHistory ||
          _currentConversationId != id) {
        return;
      }
      if ([401, 403].contains(e.response?.statusCode)) {
        _handleDioError(e, '');
      } else if (e.response?.statusCode == 404) {
        _invalidatePendingRequests();
        _currentConversationId = null;
        emit(const ChatErrorState('This conversation is no longer available.'));
      }
      // Transient failures retain the pending bubble; never replay POST.
    } catch (_) {
      // Malformed/transient history must not replace the current messages.
    } finally {
      _workingReadInFlight = false;
      if (_historyRefreshRequested && !isClosed) _scheduleWorkingRefresh();
    }
  }

  // Stop the visual reveal of an answer already received from the server.
  // Cancellation of an active request is a separate confirmed mutation.
  void stopTyping() {
    final current = state;
    if (current is! ChatLoaded || !current.isStreaming) return;
    for (final message in current.messages.reversed) {
      if (message.isStreaming) {
        _stopRevealFor = message.id;
        break;
      }
    }
  }

  Object? _cancellationOperation;
  bool get _cancellationInFlight => _cancellationOperation != null;
  bool get canCancelForeground =>
      canUseAssistant &&
      _cancelToken != null &&
      _firstClientMessageId != null &&
      !_appendWaiting &&
      !_cancellationInFlight &&
      state is ChatLoaded &&
      (state as ChatLoaded).isSending &&
      (!(state as ChatLoaded).isStreaming || _receivingLiveStream);

  // A null answerId targets the foreground root client UUID. A saved working
  // answer targets its own persisted message ID, never the whole conversation.
  Future<String?> cancelGeneration({String? answerId}) async {
    final current = state;
    if (!canUseAssistant || _cancellationInFlight || current is! ChatLoaded) {
      return null;
    }
    final foreground = answerId == null;
    final root = _firstClientMessageId;
    final conversation = _currentConversationId;
    if (foreground && !canCancelForeground) return null;
    if (answerId != null &&
        (current.isBusy ||
            conversation == null ||
            !answerId.startsWith('ai-') ||
            !current.messages.any((m) => m.id == answerId && m.isWorking))) {
      return null;
    }
    final messageId = answerId?.substring(3);
    final generation = _generation;
    final version = _conversationVersion;
    final operation = Object();
    _cancellationOperation = operation;
    emit(current.copyWith(isCancelling: true));
    try {
      final response = await _http.post(
        foreground
            ? AssistantCancellation.byRequest(root!)
            : AssistantCancellation.byMessage(conversation!, messageId!),
        options: _requestOptions(mutation: true),
      );
      if (!_isCurrent(generation) ||
          version != _conversationVersion ||
          !canUseAssistant ||
          state is! ChatLoaded) {
        return null;
      }
      _requireStatus(response, 200);
      final confirmation = AssistantCancellation.fromJson(
        response.data,
        expectedClientId: foreground ? root : null,
        expectedConversationId: conversation,
        expectedMessageId: messageId,
      );
      // Invalidate any history read or ask reply that started before confirmation.
      ++_generation;
      _needsHistoryRefresh = false;
      final active = state as ChatLoaded;
      if (foreground &&
          root != null &&
          active.messages.any((m) => m.id == root && m.role == ChatRole.user)) {
        _cancelToken?.cancel('Server confirmed cancellation');
        if (_turnQuotes.isEmpty) {
          final first = active.messages.indexWhere((m) => m.id == root);
          _turnQuotes = active.messages
              .skip(first)
              .expand((m) => m.quotedExcerpts)
              .toSet()
              .toList();
        }
        _acceptDeferredTurn(
          confirmation.conversationId,
          confirmation.messageId,
          root,
          'cancelled',
        );
      } else {
        final latest = state as ChatLoaded;
        final id = 'ai-${confirmation.messageId}';
        if (latest.messages.any((m) => m.id == id)) {
          emit(
            latest.copyWith(
              messages: [
                for (final m in latest.messages)
                  if (m.id == id)
                    ChatMessage(
                      id: m.id,
                      role: ChatRole.ai,
                      content: 'Generation cancelled.',
                      timestamp: m.timestamp,
                      isCancelled: true,
                      replyToQuestion: m.replyToQuestion,
                    )
                  else
                    m,
              ],
            ),
          );
        } else if (foreground && canReadHistory) {
          // A racing edit error may have restored earlier history. Reconcile
          // the confirmed persisted conversation instead of inventing a turn.
          _currentConversationId = confirmation.conversationId;
          emit(
            latest.copyWith(
              currentSessionId: confirmation.conversationId,
              isSending: false,
              isStreaming: false,
              clearError: true,
            ),
          );
        }
      }
      if (canReadHistory) await refreshWorkingAnswers(force: true);
      return confirmation.aiAcknowledged
          ? 'Generation cancelled.'
          : 'Generation cancelled on the server. AI interruption is not confirmed.';
    } on DioException catch (error) {
      if (!_isCurrent(generation) || version != _conversationVersion) {
        return null;
      }
      if ([401, 403].contains(error.response?.statusCode)) {
        _handleDioError(error, '');
        return 'Cancellation is not permitted.';
      }
      if (canReadHistory) await refreshWorkingAnswers(force: true);
      return error.response?.statusCode == 409 ||
              error.response?.statusCode == 404
          ? 'The request is not confirmed active. Refresh or try again if it is still working.'
          : 'Cancellation could not be confirmed. The request may still be working.';
    } catch (_) {
      if (!_isCurrent(generation) || version != _conversationVersion) {
        return null;
      }
      return 'Cancellation could not be confirmed. Refresh the conversation.';
    } finally {
      if (identical(_cancellationOperation, operation)) {
        _cancellationOperation = null;
        final latest = state;
        if (_sessionValid && latest is ChatLoaded) {
          emit(latest.copyWith(isCancelling: false));
          _scheduleWorkingRefresh();
        }
      }
    }
  }

  Future<bool> retryFailedTurn(String answerId) async {
    final current = state;
    if (!canSend || current is! ChatLoaded || current.isBusy) return false;
    final index = current.messages.indexWhere(
      (m) =>
          m.id == answerId &&
          m.role == ChatRole.ai &&
          m.hasError &&
          m.replyToQuestion != null,
    );
    if (index <= 0) return false;
    final question = current.messages[index - 1];
    if (question.role != ChatRole.user ||
        answerId != 'ai-${question.id}' ||
        AssistantPermissionPolicy.isRedacted(question.content)) {
      return false;
    }
    // Explicit retry is a new turn, never an automatic replay of a POST.
    return sendMessage(
      question.content,
      quotedExcerpts: question.quotedExcerpts,
    );
  }

  Future<String?> conversationMarkdown(ChatSession session) async {
    final generation = _generation;
    final current = state;
    if (!canReadHistory ||
        current is! ChatLoaded ||
        current.isBusy ||
        !current.sessions.any((item) => item.id == session.id)) {
      return null;
    }
    try {
      final response = await _http.get(
        ApiEndpoints.getConversationMessages(session.id),
        options: _requestOptions(),
      );
      if (!_isCurrent(generation) || !canReadHistory) return null;
      _requireStatus(response, 200);
      final rows = response.data as List;
      final ordered = rows
          .map((row) => Map<String, dynamic>.from(row as Map))
          .toList();
      ordered.sort(
        (a, b) =>
            (a['sequenceNumber'] as num).compareTo(b['sequenceNumber'] as num),
      );
      final output = <String>[
        '# ${session.title.replaceAll(RegExp(r'[\r\n]'), ' ')}',
        '',
      ];
      for (final row in ordered) {
        final redacted =
            AssistantPermissionPolicy.isRedacted(row['question']) ||
            AssistantPermissionPolicy.isRedacted(row['answer']);
        output.addAll([
          '## You',
          '',
          redacted
              ? AssistantPermissionPolicy.redactedContent
              : row['question'] as String,
          '',
        ]);
        if (row['status'] == 'answered') {
          output.addAll([
            '## Jarvis',
            '',
            redacted
                ? AssistantPermissionPolicy.redactedContent
                : row['answer'] as String,
            '',
          ]);
        } else {
          output.addAll([
            '## Jarvis',
            '',
            row['status'] == 'failed'
                ? '[Failed]'
                : row['status'] == 'cancelled'
                ? '[Cancelled]'
                : '[Pending or unavailable]',
            '',
          ]);
        }
      }
      if (!_isCurrent(generation) || !canReadHistory) return null;
      return output.join('\n');
    } catch (_) {
      return null;
    }
  }

  List<String> _parseQuotes(dynamic raw) {
    if (raw is! List) return const [];
    return raw
        .map((e) => e.toString())
        .where((e) => e.trim().isNotEmpty)
        .toList();
  }

  List<ChatMessage> _parseHistory(List data) {
    final rows = data
        .map((item) => Map<String, dynamic>.from(item as Map))
        .toList();
    rows.sort(
      (a, b) =>
          (a['sequenceNumber'] as num).compareTo(b['sequenceNumber'] as num),
    );
    final knownMessages = <String, ChatMessage>{
      if (state is ChatLoaded)
        for (final message in (state as ChatLoaded).messages)
          message.id: message,
    };
    final seen = <String>{};
    final result = <ChatMessage>[];
    for (final row in rows) {
      final id = row['id'] as String;
      if (id.isEmpty || !seen.add(id)) {
        throw const FormatException('Invalid message ID.');
      }
      final timestamp = DateTime.parse(row['createdAt'] as String);
      final status = row['status'] as String;
      final answered = status.toLowerCase() == 'answered';
      final working = _workingStatus(status);
      final failed = status.toLowerCase() == 'failed';
      final cancelled = status.toLowerCase() == 'cancelled';
      final previousAnswer = knownMessages['ai-$id'];
      final redacted =
          AssistantPermissionPolicy.isRedacted(row['question']) ||
          AssistantPermissionPolicy.isRedacted(row['answer']);
      result.add(
        ChatMessage(
          id: id,
          role: ChatRole.user,
          content: redacted
              ? AssistantPermissionPolicy.redactedContent
              : row['question'] as String,
          timestamp: timestamp,
          hasError: !answered && !working && !failed && !cancelled,
          quotedExcerpts: redacted
              ? const []
              : row.containsKey('quotedExcerpts')
              ? _parseQuotes(row['quotedExcerpts'])
              : knownMessages[id]?.quotedExcerpts ?? const [],
        ),
      );
      if (answered) {
        result.add(
          ChatMessage(
            id: 'ai-$id',
            role: ChatRole.ai,
            content: redacted
                ? AssistantPermissionPolicy.redactedContent
                : row['answer'] as String,
            timestamp: timestamp,
            sources: redacted
                ? const []
                : ChatSourceModel.parseList(row['links']),
            replyToQuestion: redacted
                ? null
                : (previousAnswer?.isWorking == true
                      ? row['question'] as String
                      : previousAnswer?.replyToQuestion),
            revealSources:
                !redacted &&
                (previousAnswer?.isWorking == true ||
                    previousAnswer?.revealSources == true),
            meeting: redacted
                ? null
                : row.containsKey('meeting')
                ? row['meeting'] as Map<String, dynamic>?
                : knownMessages['ai-$id']?.content == row['answer']
                ? knownMessages['ai-$id']?.meeting
                : null,
            choices: redacted
                ? const []
                : row.containsKey('choices')
                ? ChatMessage.parseChoices(row['choices'])
                : knownMessages['ai-$id']?.content == row['answer']
                ? knownMessages['ai-$id']!.choices
                : const [],
          ),
        );
      } else if (!redacted && (working || failed || cancelled)) {
        final question = row['question'] as String;
        result.add(
          ChatMessage(
            id: 'ai-$id',
            role: ChatRole.ai,
            content: cancelled
                ? 'Generation cancelled.'
                : working
                ? _workingCopy(question)
                : _failedCopy(question),
            timestamp: timestamp,
            isWorking: working,
            hasError: failed,
            isCancelled: cancelled,
            replyToQuestion: question,
          ),
        );
      }
    }
    return result;
  }

  List<ChatSession> _parseSessions(dynamic data) {
    if (data is! List) {
      throw const FormatException('Invalid conversation list.');
    }
    final sessions = data
        .map(
          (item) =>
              ChatSession.fromJson(Map<String, dynamic>.from(item as Map)),
        )
        .toList();
    if (sessions.any((s) => s.id.isEmpty) ||
        sessions.map((s) => s.id).toSet().length != sessions.length) {
      throw const FormatException('Invalid conversation ID.');
    }
    return sessions;
  }

  Future<void> loadChat() async {
    if (!_sessionValid) {
      if (!isClosed) {
        emit(
          const ChatErrorState('Your session is unavailable. Reopen the chat.'),
        );
      }
      return;
    }
    final wanted = _recoverSelection();
    _invalidatePendingRequests();
    _conversationId = null;
    final generation = _generation;
    emit(const ChatLoading());
    if (!canReadHistory) {
      _currentConversationId = null;
      if (canUseAssistant) {
        emit(const ChatLoaded());
      } else {
        emit(const ChatErrorState('Assistant access is restricted.'));
      }
      return;
    }
    try {
      final response = await _http.get(
        ApiEndpoints.getConversations,
        options: _requestOptions(),
      );
      if (!_isCurrent(generation)) return;
      _requireStatus(response, 200);
      final sessions = _parseSessions(response.data);
      emit(ChatLoaded(sessions: sessions));
      for (final session in sessions) {
        if (session.id == wanted) {
          await openSession(session);
          return;
        }
      }
      _currentConversationId = null;
    } catch (e) {
      if (!_isCurrent(generation)) return;
      _handleDioError(e, '');
    }
  }

  Future<void> openSession(ChatSession session) async {
    if (!canReadHistory ||
        _deletingConversation ||
        state is! ChatLoaded ||
        session.id.isEmpty) {
      return;
    }
    _invalidatePendingRequests();
    final generation = _generation;
    _currentConversationId = session.id;
    final current = state as ChatLoaded;

    emit(
      current.copyWith(
        currentSessionId: session.id,
        isCancelling: false,
        messages: [],
        isSending: true,
        isStreaming: false,
        clearError: true,
      ),
    );

    try {
      final response = await _http.get(
        ApiEndpoints.getConversationMessages(session.id),
        options: _requestOptions(),
      );
      if (!_isCurrent(generation)) return;

      final latest = state;
      if (latest is! ChatLoaded) return;

      _requireStatus(response, 200);
      emit(
        latest.copyWith(
          messages: _parseHistory(response.data as List),
          isSending: false,
          isStreaming: false,
        ),
      );
      _scheduleWorkingRefresh();
    } catch (e) {
      if (!_isCurrent(generation)) return;
      final latest = state;
      if (latest is ChatLoaded) {
        emit(latest.copyWith(isSending: false, isStreaming: false));
      }
      _needsHistoryRefresh = true;
      _handleDioError(e, '');
    }
  }

  void newChat() {
    if (!_sessionValid || _deletingConversation || state is! ChatLoaded) return;
    _invalidatePendingRequests();
    _currentConversationId = null;
    _lastFailedMessage = null;
    final current = state as ChatLoaded;
    emit(
      current.copyWith(
        messages: [],
        isCancelling: false,
        clearSession: true,
        isSending: false,
        isStreaming: false,
        clearError: true,
      ),
    );
  }

  // ───────────────────────── Send / Append ─────────────────────────

  Future<bool> selectChoice(String answerId, String choice) async {
    final current = state;
    if (current is! ChatLoaded ||
        current.isBusy ||
        current.messages.length < 2) {
      return false;
    }
    final answer = current.messages.last;
    final question = current.messages[current.messages.length - 2];
    if (AssistantPermissionPolicy.isRedacted(answer.content) ||
        AssistantPermissionPolicy.isRedacted(question.content) ||
        answer.id != answerId ||
        answer.role != ChatRole.ai ||
        !answer.choices.contains(choice) ||
        question.role != ChatRole.user) {
      return false;
    }
    if (answer.meeting?['needsProject'] == true) return sendMessage(choice);
    final arabic = RegExp(r'[؀-ۿ]').hasMatch(question.content);
    final label = arabic ? 'الاختيار' : 'Selected option';
    return sendMessage(
      '${question.content}\n\n$label: $choice',
      quotedExcerpts: question.quotedExcerpts,
    );
  }

  Future<bool> sendMessage(
    String text, {
    List<String> quotedExcerpts = const [],
    String? transcript,
  }) async {
    if (!canSend || (transcript != null && _isTurnActive)) return false;
    final question = text.trim();
    final clientId = _uuid.v4();
    final appendId = _isTurnActive ? _firstClientMessageId : null;
    final mergedQuotes = <String>{
      if (appendId != null) ..._turnQuotes,
      ...quotedExcerpts.map((q) => q.trim()),
    }.toList();
    if (!_validInput(question, mergedQuotes)) {
      _invalidInput();
      return false;
    }
    final convVer = _conversationVersion;
    if (appendId != null) {
      _appendWaiting = true;
      final startedAt = _requestStartedAt;
      final wait = startedAt == null
          ? Duration.zero
          : const Duration(milliseconds: 300) -
                DateTime.now().difference(startedAt);
      // Keep the root registration grace period from the original client.
      if (wait > Duration.zero) await Future.delayed(wait);
      if (!_sessionValid ||
          !canUseAssistant ||
          !canReadHistory ||
          convVer != _conversationVersion) {
        return false;
      }
      // The original answer may have arrived during the grace period.
      // Wait for its presentation to finish rather than cutting it off.
      while (state is ChatLoaded &&
          !_isTurnActive &&
          (state as ChatLoaded).isBusy) {
        await Future.delayed(const Duration(milliseconds: 25));
        if (!_sessionValid ||
            !canUseAssistant ||
            !canReadHistory ||
            convVer != _conversationVersion) {
          return false;
        }
      }
      _appendWaiting = false;
      if (_needsHistoryRefresh || state is! ChatLoaded) return false;
    }
    final current = state as ChatLoaded;
    final effectiveAppend = _isTurnActive ? appendId : null;
    final effectiveQuotes = effectiveAppend == null
        ? quotedExcerpts.map((q) => q.trim()).toSet().toList()
        : mergedQuotes;
    final generation = ++_generation;
    _cancelToken?.cancel('Superseded by newer message');
    _firstClientMessageId = effectiveAppend ?? clientId;
    _turnQuotes = effectiveQuotes;
    _lastFailedMessage = question;
    _isTurnActive = true;
    final userMessage = ChatMessage(
      id: clientId,
      role: ChatRole.user,
      content: question,
      timestamp: DateTime.now(),
      quotedExcerpts: quotedExcerpts,
    );
    emit(
      current.copyWith(
        messages: [...current.messages, userMessage],
        isSending: true,
        clearError: true,
      ),
    );
    unawaited(
      _sendRequest(
        question: question,
        clientMessageId: clientId,
        appendToMessageId: effectiveAppend,
        quotedExcerpts: effectiveQuotes,
        transcript: transcript,
        generation: generation,
      ),
    );
    return true;
  }

  Future<void> _sendRequest({
    required String question,
    required String clientMessageId,
    String? appendToMessageId,
    String? transcript,
    List<String> quotedExcerpts = const [],
    required int generation,
  }) async {
    final token = CancelToken();
    _cancelToken = token;
    _requestStartedAt = DateTime.now();

    try {
      final data = <String, dynamic>{
        'question': question,
        'clientMessageId': clientMessageId,
        'transcript': ?transcript,
        if (transcript != null)
          'meetingDate': DateTime.now().toIso8601String().split('T').first,
      };
      if (quotedExcerpts.isNotEmpty) data['quotedExcerpts'] = quotedExcerpts;
      if (_currentConversationId != null) {
        data['conversationId'] = _currentConversationId;
      }
      if (appendToMessageId != null) {
        data['appendToMessageId'] = appendToMessageId;
      }

      final response = await _ask(
        data: data,
        token: token,
        generation: generation,
      );

      if (!_isCurrent(generation)) return;

      await _processSuccess(
        response: response,
        clientMessageId: clientMessageId,
        generation: generation,
        live: _enableStreaming,
      );
    } on DioException catch (e) {
      if (!_isCurrent(generation)) return;
      if (e.type == DioExceptionType.cancel) return;

      _discardLivePreview();
      _resetTurnState();
      _lastFailedMessage = question;
      _needsHistoryRefresh = true;
      _handleDioError(e, question);
      // 429 can occur after the backend persisted a failed row. Reconcile
      // known conversations read-only, without losing the rate-limit notice.
      if (e.response?.statusCode == 429 &&
          canReadHistory &&
          _currentConversationId != null) {
        await retryLastMessage(notice: _rateLimitCopy(question));
      }
    } catch (e) {
      if (!_isCurrent(generation)) return;
      _discardLivePreview();
      _resetTurnState();
      _lastFailedMessage = question;
      _needsHistoryRefresh = true;
      _handleDioError(e, question);
    }
  }

  static const _previewPrefix = 'sse-preview-';

  List<ChatMessage> _withoutLivePreview(List<ChatMessage> messages) => [
    for (final message in messages)
      if (!message.id.startsWith(_previewPrefix)) message,
  ];

  void _discardLivePreview() {
    final current = state;
    if (!_sessionValid ||
        current is! ChatLoaded ||
        !current.messages.any((m) => m.id.startsWith(_previewPrefix))) {
      return;
    }
    emit(
      current.copyWith(
        messages: _withoutLivePreview(current.messages),
        isStreaming: false,
      ),
    );
  }

  Future<Response<dynamic>> _ask({
    required Map<String, dynamic> data,
    required CancelToken token,
    required int generation,
  }) async {
    if (!_enableStreaming) {
      return _http.post(
        ApiEndpoints.askAssistant,
        data: data,
        cancelToken: token,
        options: _requestOptions(mutation: true),
      );
    }
    _receivingLiveStream = true;
    // The HTTP interceptor releases its own request registration at headers.
    // Keep this extra registration until the response body is consumed.
    CacheSession.instance.trackRequest(token);
    try {
      final response = await _http.post<ResponseBody>(
        '${ApiEndpoints.askAssistant}/stream',
        data: data,
        cancelToken: token,
        options: _requestOptions(mutation: true).copyWith(
          responseType: ResponseType.stream,
          headers: {'Accept': 'text/event-stream'},
        ),
      );
      _requireStatus(response, 200);
      final body = response.data;
      final contentType = response.headers.value(Headers.contentTypeHeader);
      if (body == null ||
          contentType == null ||
          contentType.split(';').first.trim().toLowerCase() !=
              'text/event-stream') {
        throw const FormatException('Expected an assistant event stream.');
      }
      String? correlation;
      String? messageId;
      String? conversationId;
      final preview = StringBuffer();
      final previewId = '$_previewPrefix$generation';
      await for (final event in AssistantSseEvent.decode(body.stream)) {
        if (!_isCurrent(generation) || !canUseAssistant || token.isCancelled) {
          throw DioException(
            requestOptions: response.requestOptions,
            type: DioExceptionType.cancel,
          );
        }
        final payload = event.data;
        if (event.name == 'error') {
          final status = payload['status'];
          if (status is! int || status < 400 || status > 599) {
            throw const FormatException('Invalid assistant stream error.');
          }
          throw DioException(
            requestOptions: response.requestOptions,
            response: Response<dynamic>(
              requestOptions: response.requestOptions,
              statusCode: status,
              data: payload,
            ),
            type: DioExceptionType.badResponse,
          );
        }
        if (event.name == 'started') {
          if (correlation != null ||
              payload['clientMessageId'] != data['clientMessageId'] ||
              payload['correlationId'] is! String ||
              (payload['correlationId'] as String).isEmpty ||
              payload['messageId'] is! String ||
              (payload['messageId'] as String).isEmpty ||
              payload['conversationId'] is! String ||
              (payload['conversationId'] as String).isEmpty ||
              (data['conversationId'] != null &&
                  data['conversationId'] != payload['conversationId'])) {
            throw const FormatException(
              'Unexpected assistant stream identity.',
            );
          }
          correlation = payload['correlationId'] as String;
          messageId = payload['messageId'] as String;
          conversationId = payload['conversationId'] as String;
          _currentConversationId = conversationId;
          continue;
        }
        if (correlation == null || payload['correlationId'] != correlation) {
          throw const FormatException('Assistant stream identity changed.');
        }
        if (event.name == 'delta') {
          final text = payload['text'];
          if (text is! String) {
            throw const FormatException('Invalid assistant delta.');
          }
          if (text.isEmpty) continue;
          preview.write(text);
          if (preview.length > 4000000) {
            throw const FormatException('Assistant response is too large.');
          }
          final current = state;
          if (current is! ChatLoaded) {
            throw const FormatException(
              'Assistant conversation is unavailable.',
            );
          }
          emit(
            current.copyWith(
              messages: [
                ..._withoutLivePreview(current.messages),
                ChatMessage(
                  id: previewId,
                  role: ChatRole.ai,
                  content: preview.toString(),
                  timestamp: DateTime.now(),
                  isStreaming: true,
                ),
              ],
              isSending: true,
              isStreaming: true,
            ),
          );
          continue;
        }
        if (event.name == 'completed' || event.name == 'cancelled') {
          if (payload['conversationId'] != conversationId ||
              payload['messageId'] != messageId ||
              (event.name == 'cancelled' && payload['status'] != 'cancelled')) {
            throw const FormatException(
              'Unconfirmed assistant terminal event.',
            );
          }
          return Response<dynamic>(
            requestOptions: response.requestOptions,
            statusCode: 200,
            data: payload,
          );
        }
        throw const FormatException('Unexpected assistant stream event.');
      }
      throw const FormatException('Assistant stream ended before completion.');
    } finally {
      CacheSession.instance.releaseRequest(token);
      if (generation == _generation) _receivingLiveStream = false;
    }
  }

  Future<void> _processSuccess({
    required Response response,
    required String clientMessageId,
    required int generation,
    bool live = false,
  }) async {
    if (response.statusCode != 202) _requireStatus(response, 200);
    if (!_isCurrent(generation)) return;
    if (response.data is! Map) {
      throw const FormatException('Invalid assistant response.');
    }
    final data = Map<String, dynamic>.from(response.data as Map);
    final conversationId = data['conversationId'];
    final messageId = data['messageId'];
    final answer = data['answer'];
    final status = (data['status'] as String? ?? '').toLowerCase();
    if (response.statusCode == 202 && status != 'working') {
      throw const FormatException('Invalid deferred assistant response.');
    }
    if (conversationId is! String ||
        conversationId.isEmpty ||
        messageId is! String ||
        messageId.isEmpty) {
      throw const FormatException('Incomplete assistant response.');
    }
    if (_workingStatus(status) || status == 'failed' || status == 'cancelled') {
      _acceptDeferredTurn(conversationId, messageId, clientMessageId, status);
      return;
    }
    if (answer is! String || answer.trim().isEmpty) {
      throw const FormatException('Incomplete assistant response.');
    }
    _currentConversationId = conversationId;
    _discardLivePreview();
    final sources = ChatSourceModel.parseList(data['links']);
    final rootId = _firstClientMessageId ?? clientMessageId;
    final savedQuotes = List<String>.of(_turnQuotes);
    _resetTurnState();
    _lastFailedMessage = null;
    final latest = state;
    if (latest is! ChatLoaded) return;
    final aiMessageId = 'ai-$messageId';
    final aiMessage = ChatMessage(
      id: aiMessageId,
      role: ChatRole.ai,
      content: live ? answer : '',
      timestamp: DateTime.now(),
      isStreaming: !live,
      revealSources: true,
      sources: sources,
      choices: ChatMessage.parseChoices(
        data['choices'] ??
            (data['meeting'] is Map ? data['meeting']['choices'] : null),
      ),
      meeting: data['meeting'] is Map<String, dynamic> ? data['meeting'] : null,
    );
    final updatedMessages = latest.messages.map((m) {
      if (m.id != rootId) return m;
      return ChatMessage(
        id: messageId,
        role: m.role,
        content: m.content,
        timestamp: m.timestamp,
        quotedExcerpts: savedQuotes.isEmpty ? m.quotedExcerpts : savedQuotes,
      );
    }).toList();
    emit(
      latest.copyWith(
        currentSessionId: conversationId,
        messages: [...updatedMessages, aiMessage],
        isSending: true,
        isStreaming: !live,
      ),
    );
    if (!live) {
      await _streamResponse(
        messageId: aiMessageId,
        fullText: answer,
        generation: generation,
      );
    }
    if (!_isCurrent(generation)) return;
    // A user with Ask but without ReadHistory may receive the current answer,
    // but cannot fetch or reopen persisted history.
    if (!canReadHistory) {
      if (state is ChatLoaded) {
        emit(
          (state as ChatLoaded).copyWith(isSending: false, isStreaming: false),
        );
      }
      return;
    }
    // Server history is authoritative for appended/edited turns and persisted IDs.
    // A refresh failure must not discard the answer that was already received.
    try {
      final history = await _http.get(
        ApiEndpoints.getConversationMessages(conversationId),
        options: _requestOptions(),
      );
      if (!_isCurrent(generation)) return;
      _requireStatus(history, 200);
      final refreshed = _parseHistory(history.data as List);
      final current = state;
      if (current is ChatLoaded) emit(current.copyWith(messages: refreshed));
      final list = await _http.get(
        ApiEndpoints.getConversations,
        options: _requestOptions(),
      );
      if (!_isCurrent(generation)) return;
      _requireStatus(list, 200);
      final currentList = state;
      if (currentList is ChatLoaded) {
        emit(currentList.copyWith(sessions: _parseSessions(list.data)));
      }
    } catch (e) {
      if (!_isCurrent(generation)) return;
      if (e is DioException && [401, 403].contains(e.response?.statusCode)) {
        _emitError(
          e.response?.statusCode == 403
              ? ChatErrorType.forbidden
              : ChatErrorType.unauthorized,
        );
        return;
      }
      _needsHistoryRefresh = true;
      _emitError(ChatErrorType.unknown);
    } finally {
      if (_isCurrent(generation) && state is ChatLoaded) {
        emit(
          (state as ChatLoaded).copyWith(isSending: false, isStreaming: false),
        );
        _scheduleWorkingRefresh();
      }
    }
  }

  void _acceptDeferredTurn(
    String conversationId,
    String messageId,
    String clientMessageId,
    String status,
  ) {
    _discardLivePreview();
    final current = state;
    if (current is! ChatLoaded) return;
    final root = _firstClientMessageId ?? clientMessageId;
    final first = current.messages.indexWhere((m) => m.id == root);
    if (first < 0) throw const FormatException('Missing original question.');
    // The existing append contract groups unanswered questions into one row.
    final grouped = current.messages.sublist(first);
    if (grouped.any((m) => m.role != ChatRole.user)) {
      throw const FormatException('Unexpected deferred turn layout.');
    }
    final question = grouped.map((m) => m.content).join('\n');
    final quotes = List<String>.of(_turnQuotes);
    final time = grouped.first.timestamp;
    final working = _workingStatus(status);
    final cancelled = status == 'cancelled';
    _currentConversationId = conversationId;
    _resetTurnState();
    _lastFailedMessage = null;
    final sessions = List<ChatSession>.of(current.sessions);
    if (canReadHistory && !sessions.any((s) => s.id == conversationId)) {
      sessions.insert(
        0,
        ChatSession(
          id: conversationId,
          title: String.fromCharCodes(question.runes.take(60)),
          lastMessageAt: time,
        ),
      );
    }
    emit(
      current.copyWith(
        currentSessionId: conversationId,
        sessions: sessions,
        messages: [
          ...current.messages.take(first),
          ChatMessage(
            id: messageId,
            role: ChatRole.user,
            content: question,
            timestamp: time,
            quotedExcerpts: quotes,
          ),
          ChatMessage(
            id: 'ai-$messageId',
            role: ChatRole.ai,
            content: cancelled
                ? 'Generation cancelled.'
                : working
                ? _workingCopy(question)
                : _failedCopy(question),
            timestamp: time,
            isWorking: working,
            hasError: !working && !cancelled,
            isCancelled: cancelled,
            replyToQuestion: question,
          ),
        ],
        isSending: false,
        isStreaming: false,
        clearError: true,
      ),
    );
    _scheduleWorkingRefresh();
  }

  // ───────────────────────── Errors ─────────────────────────

  String _rateLimitCopy(String question) => RegExp(r'[؀-ۿ]').hasMatch(question)
      ? 'عندك سؤالين شغالين دلوقتي. استنى لما واحد منهم يخلص قبل ما تبعت سؤال جديد.'
      : 'Two questions are already working. Wait for one to finish before sending another.';

  void _handleDioError(dynamic e, String failedText) {
    if (e is DioException) {
      if (e.type == DioExceptionType.connectionTimeout ||
          e.type == DioExceptionType.connectionError) {
        _emitError(ChatErrorType.network, failedText: failedText);
      } else if (e.type == DioExceptionType.receiveTimeout ||
          e.type == DioExceptionType.sendTimeout) {
        _emitError(ChatErrorType.timeout, failedText: failedText);
      } else {
        final status = e.response?.statusCode;
        final raw = e.response?.data;
        if (status != null &&
            raw is Map &&
            raw['traceId'] is String &&
            raw['code'] is String &&
            status != 401 &&
            status != 403) {
          final problem = ApiProblemDetails.fromBody(raw, status: status);
          _emitError(
            status >= 500 ? ChatErrorType.server : ChatErrorType.unknown,
            failedText: failedText,
            message:
                '${problem.message}${problem.traceId == null ? '' : ' (Trace: ${problem.traceId})'}',
          );
          return;
        }
        if (status == 401) {
          _emitError(ChatErrorType.unauthorized, failedText: failedText);
        } else if (status == 403) {
          _emitError(ChatErrorType.forbidden, failedText: failedText);
        } else if (status == 409) {
          _emitError(
            ChatErrorType.unknown,
            failedText: failedText,
            message: 'The conversation changed while processing your request.',
          );
        } else if (status == 429) {
          _emitError(
            ChatErrorType.unknown,
            failedText: failedText,
            message: _rateLimitCopy(failedText),
          );
        } else if (status == 400) {
          _emitError(ChatErrorType.badRequest, failedText: failedText);
        } else if (status != null && status >= 500) {
          _emitError(ChatErrorType.server, failedText: failedText);
        } else {
          _emitError(ChatErrorType.unknown, failedText: failedText);
        }
      }
    } else {
      _emitError(ChatErrorType.unknown, failedText: failedText);
    }
  }

  void _emitError(ChatErrorType type, {String? failedText, String? message}) {
    if (!_sessionValid) return;
    if (type == ChatErrorType.unauthorized || type == ChatErrorType.forbidden) {
      _invalidatePendingRequests();
      _currentConversationId = null;
      emit(ChatErrorState(ChatError.fromType(type).message));
      // The shared Dio interceptor owns permission refresh. Never resend here.
      return;
    }
    if (state is! ChatLoaded) {
      emit(ChatErrorState(ChatError.fromType(type).message));
      return;
    }
    final current = state as ChatLoaded;
    final hasPendingHttp = _cancelToken != null && !_cancelToken!.isCancelled;
    emit(
      current.copyWith(
        error: _needsHistoryRefresh
            ? ChatError(
                type: type,
                message:
                    '${_currentConversationId == null ? 'Refresh the conversation list and check whether your question was saved.' : 'Refresh the conversation before sending again.'} ${message ?? ChatError.fromType(type).message}',
              )
            : message != null
            ? ChatError(
                type: type,
                message: message,
                failedMessageText: failedText,
              )
            : ChatError.fromType(
                type,
                failedText: failedText ?? _lastFailedMessage,
              ),
        isSending: hasPendingHttp,
        isStreaming: false,
      ),
    );
  }

  Future<void> editMessage(String messageId, String newText) async {
    if (!canSend ||
        !canReadHistory ||
        state is! ChatLoaded ||
        (state as ChatLoaded).isBusy ||
        _currentConversationId == null ||
        (state as ChatLoaded).messages.any((m) => m.isWorking)) {
      return;
    }
    final current = state as ChatLoaded;

    final index = current.messages.indexWhere((m) => m.id == messageId);
    if (index == -1 ||
        current.messages[index].role != ChatRole.user ||
        AssistantPermissionPolicy.isRedacted(current.messages[index].content) ||
        !current.messages.any(
          (m) =>
              m.id == 'ai-$messageId' &&
              !m.isWorking &&
              !m.hasError &&
              !m.isCancelled &&
              !AssistantPermissionPolicy.isRedacted(m.content),
        )) {
      return;
    }
    final quotes = current.messages[index].quotedExcerpts;
    if (!_validInput(newText, quotes)) {
      _invalidInput();
      return;
    }
    _invalidatePendingRequests();
    final generation = _generation;
    final updatedMessages = current.messages.sublist(0, index);
    final clientMessageId = _uuid.v4();
    _firstClientMessageId = clientMessageId;

    final userMessage = ChatMessage(
      id: clientMessageId,
      role: ChatRole.user,
      content: newText,
      timestamp: DateTime.now(),
      quotedExcerpts: quotes,
    );

    _lastFailedMessage = newText;

    emit(
      current.copyWith(
        messages: [...updatedMessages, userMessage],
        isSending: true,
        isStreaming: false,
        clearError: true,
      ),
    );

    _turnQuotes = List.of(quotes);
    final token = CancelToken();
    _cancelToken = token;
    _requestStartedAt = DateTime.now();

    try {
      final data = <String, dynamic>{
        'question': newText,
        'editedMessageId': messageId,
        'clientMessageId': clientMessageId,
      };
      if (quotes.isNotEmpty) data['quotedExcerpts'] = quotes;
      if (_currentConversationId != null) {
        data['conversationId'] = _currentConversationId;
      }

      final response = await _ask(
        data: data,
        token: token,
        generation: generation,
      );

      if (!_isCurrent(generation)) return;

      await _processSuccess(
        response: response,
        clientMessageId: clientMessageId,
        generation: generation,
        live: _enableStreaming,
      );
    } catch (e) {
      if (e is DioException && e.type == DioExceptionType.cancel) return;
      if (!_isCurrent(generation)) return;
      _discardLivePreview();
      _resetTurnState();
      _needsHistoryRefresh = true;
      emit(current.copyWith(isSending: false, isStreaming: false));
      _handleDioError(e, newText);
    }
  }

  Future<bool> renameConversation(String id, String title) async {
    final clean = title.trim();
    if (clean.isEmpty || clean.length > 80) return false;
    return _updateConversation(id, 'title', {'title': clean});
  }

  Future<bool> setConversationPinned(String id, bool isPinned) =>
      _updateConversation(id, 'pin', {'isPinned': isPinned});

  Future<bool> _updateConversation(
    String id,
    String action,
    Map<String, dynamic> data,
  ) async {
    final current = state;
    if (!canReadHistory ||
        current is! ChatLoaded ||
        current.isBusy ||
        _needsHistoryRefresh ||
        !current.sessions.any((s) => s.id == id)) {
      return false;
    }
    final generation = ++_generation;
    _deletingConversation = true;
    emit(current.copyWith(isSending: true, clearError: true));
    try {
      final response = await _http.put(
        '${ApiEndpoints.getConversations}/${Uri.encodeComponent(id)}/$action',
        data: data,
        options: _requestOptions(mutation: true),
      );
      if (!_isCurrent(generation) || !canReadHistory) return false;
      _requireStatus(response, 204);
      final list = await _http.get(
        ApiEndpoints.getConversations,
        options: _requestOptions(),
      );
      if (!_isCurrent(generation) || !canReadHistory) return false;
      _requireStatus(list, 200);
      final latest = state;
      if (latest is! ChatLoaded) return false;
      emit(
        latest.copyWith(sessions: _parseSessions(list.data), clearError: true),
      );
      return true;
    } catch (error) {
      if (!_isCurrent(generation) || !canReadHistory) return false;
      _needsHistoryRefresh = true;
      _handleDioError(error, '');
      return false;
    } finally {
      _deletingConversation = false;
      if (_isCurrent(generation) && state is ChatLoaded) {
        emit((state as ChatLoaded).copyWith(isSending: false));
        _scheduleWorkingRefresh();
      }
    }
  }

  Future<bool> deleteConversation(String id) async {
    final current = state;
    if (!canDeleteHistory ||
        current is! ChatLoaded ||
        current.isBusy ||
        _needsHistoryRefresh ||
        !current.sessions.any((s) => s.id == id)) {
      return false;
    }
    final generation = ++_generation;
    _deletingConversation = true;
    emit(current.copyWith(isSending: true, clearError: true));
    try {
      final response = await _http.delete(
        ApiEndpoints.deleteConversation(id),
        options: _requestOptions(mutation: true),
      );
      if (!_isCurrent(generation)) return false;
      _requireStatus(response, 204);
      final latest = state;
      if (latest is! ChatLoaded) return false;
      final updated = latest.sessions.where((s) => s.id != id).toList();
      _deletingConversation = false;
      if (latest.currentSessionId == id) {
        newChat();
      }
      final after = state;
      if (after is ChatLoaded) {
        emit(
          after.copyWith(sessions: updated, isSending: false, clearError: true),
        );
      }
      return true;
    } catch (e) {
      if (!_isCurrent(generation)) return false;
      _needsHistoryRefresh = true;
      _handleDioError(e, '');
      return false;
    } finally {
      _deletingConversation = false;
      if (_isCurrent(generation) && state is ChatLoaded) {
        emit((state as ChatLoaded).copyWith(isSending: false));
      }
    }
  }

  Future<void> _streamResponse({
    required String messageId,
    required String fullText,
    required int generation,
  }) async {
    final chunks = _splitIntoChunks(fullText);
    String accumulated = '';

    for (final chunk in chunks) {
      await Future<void>.delayed(const Duration(milliseconds: 24));
      if (!_isCurrent(generation)) return;
      if (_stopRevealFor == messageId) break;
      accumulated += chunk;
      final latest = state;
      if (latest is! ChatLoaded) return;

      final updatedMessages = latest.messages.map((m) {
        if (m.id == messageId) return m.copyWith(content: accumulated);
        return m;
      }).toList();

      emit(
        latest.copyWith(
          messages: updatedMessages,
          isSending: true,
          isStreaming: true,
        ),
      );
    }

    if (!_isCurrent(generation)) return;
    final latest = state;
    if (latest is! ChatLoaded) return;

    _stopRevealFor = null;
    final completedMessages = latest.messages.map((m) {
      if (m.id == messageId) {
        return m.copyWith(content: fullText, isStreaming: false);
      }
      return m;
    }).toList();

    final anyStreaming = completedMessages.any((m) => m.isStreaming);
    emit(
      latest.copyWith(
        messages: completedMessages,
        isStreaming: anyStreaming,
        isSending: true,
      ),
    );
  }

  Iterable<String> _splitIntoChunks(String text) =>
      ChatComposerPolicy.chunks(text);

  Future<void> retryLastMessage({String? notice}) async {
    if (!canReadHistory ||
        !_needsHistoryRefresh ||
        state is! ChatLoaded ||
        (state as ChatLoaded).isBusy) {
      return;
    }
    final id = _currentConversationId;
    final current = state as ChatLoaded;
    final generation = ++_generation;
    emit(current.copyWith(isSending: true, isStreaming: false));
    try {
      // The conversation may not yet be present in the sidebar, even when
      // an earlier answer returned its authoritative ID.
      if (id != null) {
        final history = await _http.get(
          ApiEndpoints.getConversationMessages(id),
          options: _requestOptions(),
        );
        if (!_isCurrent(generation)) return;
        _requireStatus(history, 200);
        final refreshed = _parseHistory(history.data as List);
        final latest = state as ChatLoaded;
        emit(latest.copyWith(messages: refreshed));
      }
      final list = await _http.get(
        ApiEndpoints.getConversations,
        options: _requestOptions(),
      );
      if (!_isCurrent(generation)) return;
      _requireStatus(list, 200);
      final sessions = _parseSessions(list.data);
      _needsHistoryRefresh = false;
      _lastFailedMessage = null;
      final latest = state as ChatLoaded;
      if (id == null) {
        // No known ID: only the user can select the relevant saved chat.
        emit(ChatLoaded(sessions: sessions));
      } else {
        emit(
          latest.copyWith(
            sessions: sessions,
            isSending: false,
            clearError: notice == null,
            error: notice == null
                ? null
                : ChatError(type: ChatErrorType.unknown, message: notice),
          ),
        );
      }
    } catch (error) {
      if (!_isCurrent(generation)) return;
      if (error is DioException &&
          error.response?.statusCode == 404 &&
          id != null) {
        _invalidatePendingRequests();
        _currentConversationId = null;
        emit(const ChatErrorState('This conversation is no longer available.'));
        return;
      }
      _needsHistoryRefresh = true;
      _handleDioError(error, '');
    } finally {
      if (_isCurrent(generation) && state is ChatLoaded) {
        emit(
          (state as ChatLoaded).copyWith(isSending: false, isStreaming: false),
        );
        _scheduleWorkingRefresh();
      }
    }
  }

  void deleteFailedMessage() {
    if (state is! ChatLoaded || _needsHistoryRefresh) return;
    final current = state as ChatLoaded;
    final messages = List<ChatMessage>.from(current.messages);
    if (messages.isNotEmpty && messages.last.hasError) messages.removeLast();
    emit(current.copyWith(messages: messages, clearError: true));
    _lastFailedMessage = null;
  }

  void dismissError() {
    if (state is! ChatLoaded || _needsHistoryRefresh) return;
    emit((state as ChatLoaded).copyWith(clearError: true));
  }

  void clearChat() {
    newChat();
  }

  void _resetTurnState() {
    _receivingLiveStream = false;
    _isTurnActive = false;
    _firstClientMessageId = null;
    _turnQuotes = [];
    _cancelToken = null;
    _requestStartedAt = null;
  }

  void _invalidatePendingRequests() {
    _cancellationOperation = null;
    _workingTimer?.cancel();
    _workingTimer = null;
    _historyRefreshRequested = false;
    _stopRevealFor = null;
    _generation++;
    _conversationVersion++;
    _appendWaiting = false;
    _needsHistoryRefresh = false;
    _lastFailedMessage = null;
    if (_cancelToken != null && !_cancelToken!.isCancelled) {
      _cancelToken!.cancel('Conversation changed');
    }
    _resetTurnState();
  }

  @override
  Future<void> close() async {
    _session.userNotifier.removeListener(_onSessionChanged);
    _invalidatePendingRequests();
    _guard = null;
    await _permissionSubscription?.cancel();
    await _closeAssistantRealtime();
    return super.close();
  }
}
