import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:syntrace/core/realtime/signalr_client.dart';
import 'package:syntrace/core/realtime/signalr_config.dart';
import 'package:syntrace/core/realtime/signalr_connection_state.dart';
import 'package:syntrace/core/services/current_user_service.dart';
import 'package:syntrace/core/permissions/permission_runtime.dart';
import 'package:syntrace/core/permissions/permission_state.dart';
import '../controllers/meeting_access_controller.dart';

import '../../data/models/live_meeting_capabilities.dart';
import '../../data/repositories/live_meeting_repository.dart';

class MeetingIntelligenceController extends ChangeNotifier {
  MeetingIntelligenceController({
    required this.meetingId,
    LiveMeetingRepository? repository,
    bool allowRevalidation = true,
  }) : _repository = repository ?? LiveMeetingRepository(),
       _allowRevalidation = allowRevalidation {
    CurrentUserService.instance.userNotifier.addListener(_checkAccess);

    _permissions = PermissionRuntime.instance.cubit.stream.listen(
      (_) => _checkAccess(),
    );
  }

  final String meetingId;
  LiveMeetingRepository _repository;
  final MeetingAccessController _access = MeetingAccessController();
  final bool _allowRevalidation;

  SignalRClient? _client;
  StreamSubscription<dynamic>? _connection;
  StreamSubscription<dynamic>? _permissions;

  LiveMeetingCapabilities? capabilities;

  final Map<int, Map<String, dynamic>> _segments = {};

  List<Map<String, dynamic>> suggestions = [];
  Map<String, dynamic>? answer;
  String? _evidenceScopeId;
  String? _lastAskedQuestion;
  String? _lastAskStatus;
  bool _lastAskResponseReceived = false;

  String? get lastAskedQuestion => canUseCopilot ? _lastAskedQuestion : null;
  String? get lastAskStatus => canUseCopilot ? _lastAskStatus : null;
  bool get lastAskResponseReceived => canUseCopilot && _lastAskResponseReceived;

  void _clearQuestionState() {
    _lastAskedQuestion = null;
    _lastAskStatus = null;
    _lastAskResponseReceived = false;
  }

  int _after = 0;

  final Set<String> _recoveredOperations = {};

  Timer? _accessTimer;

  bool _disposed = false;
  bool _refreshing = false;
  bool _pending = false;
  bool _acting = false;

  bool loading = true;
  bool isBusy = false;
  bool connected = false;

  String? error;
  String? notice;

  bool get isCurrent => !_disposed && _repository.isCurrent;

  bool _isCurrentRepository(LiveMeetingRepository repository) =>
      isCurrent && identical(_repository, repository) && repository.isCurrent;

  bool get canReadTranscript =>
      isCurrent && capabilities?.canReadTranscript == true;

  bool get canUseCopilot => isCurrent && capabilities?.canUseCopilot == true;

  bool get acting => _acting || _refreshing;
  int transcriptSequence = 0;
  int analyzedSequence = 0;
  bool get awaitingAnalysis =>
      canUseCopilot && (isBusy || analyzedSequence < transcriptSequence);

  List<Map<String, dynamic>> get transcript {
    if (!canReadTranscript) return [];

    final entries = _segments.entries.toList()
      ..sort((a, b) => a.key.compareTo(b.key));

    return entries.map((entry) => entry.value).toList(growable: false);
  }

  void _emit() {
    if (!_disposed) notifyListeners();
  }

  void _clearProtectedData() {
    notice = null;
    _clearQuestionState();
    _evidenceScopeId = null;
    // Keep consumed IDs across transient refresh errors to prevent replay.
    _segments.clear();
    _after = 0;
    transcriptSequence = 0;
    analyzedSequence = 0;
    suggestions = [];
    answer = null;
    isBusy = false;
  }

  void revoke() {
    if (_disposed) return;
    _accessTimer?.cancel();
    capabilities = null;
    connected = false;
    loading = false;
    _clearProtectedData();
    _recoveredOperations.clear();
    _repository.dispose();
    unawaited(_stopRealtime());
    error = 'Meeting access revoked.';
    _emit();
  }

  void replaceRepository(LiveMeetingRepository next) {
    if (_disposed || identical(_repository, next)) return;
    final old = _repository;
    _repository = next;
    old.dispose();
    // Reset the realtime transport with the same authorization fence.
    unawaited(_stopRealtime());
    // A new guard does not authorize data or operations from the old guard.
    capabilities = null;
    _clearProtectedData();
    loading = true;
    error = null;
    _pending = true;
    _emit();
    unawaited(_refreshAndWatch());
  }

  void _checkAccess() {
    if (_disposed) return;

    if (!_repository.isCurrent) {
      // During a same-session revalidateResources: true permission refresh,
      // wait for the server verdict before wiping an active participant's UI.
      final pState = PermissionRuntime.instance.cubit.state;
      if (_allowRevalidation &&
          _access.sameSession &&
          (pState.status == PermissionStatus.loading ||
              (pState.status == PermissionStatus.ready &&
                  _access.canReadMeetings))) {
        capabilities = null;
        _clearProtectedData();
        loading = true;
        _emit();
        return;
      }

      capabilities = null;
      connected = false;
      _clearProtectedData();

      error = 'Meeting access changed. Reopen the meeting.';

      _recoveredOperations.clear();
      _repository.dispose();
      unawaited(_stopRealtime());

      _emit();
    }
  }

  Future<void> initialize() async {
    // Preserve the ordinary 20-second access check and reconnect cadence.
    // Only reread the HTTP state sooner when a known result is outstanding
    // and SignalR cannot deliver it. Never repeat a POST or queue busy reads.
    _accessTimer ??= Timer.periodic(const Duration(seconds: 4), (timer) {
      if (!isCurrent) {
        _checkAccess();
      } else if (timer.tick % 5 == 0) {
        unawaited(_refreshAndWatch());
      } else if (!connected && awaitingAnalysis && !acting && error == null) {
        unawaited(refresh());
      }
    });
    await _refreshAndWatch();
  }

  Future<void> _refreshAndWatch() async {
    await refresh();
    await _startRealtime();
  }

  Future<void> _startRealtime() async {
    if (!isCurrent || (!canReadTranscript && !canUseCopilot)) {
      return;
    }

    if (_client != null) return;

    final client = SignalRClient(url: SignalRConfig.projectStatusUrl);

    _client = client;

    client.on('meetingRoomChanged', (arguments) {
      if (!isCurrent ||
          !identical(_client, client) ||
          !client.isConnected ||
          arguments == null ||
          arguments.isEmpty) {
        return;
      }

      final payload = arguments.first;

      if (payload is! Map || payload['meetingId'] != meetingId) {
        return;
      }

      unawaited(refresh());
    });

    _connection = client.states.listen((state) {
      if (!isCurrent || !identical(_client, client)) return;

      if (state == SignalRConnectionState.connected) {
        unawaited(_subscribe(client));
      } else {
        connected = false;
        _emit();
        if (state == SignalRConnectionState.failed ||
            state == SignalRConnectionState.disconnected) {
          unawaited(_stopRealtime());
        }
      }
    });

    try {
      await client.connect();
    } catch (_) {
      if (identical(_client, client)) {
        await _stopRealtime();
        _emit();
      }
      // HTTP refresh continues every 20 seconds and retries the read-only watch.
    }
  }

  Future<void> _subscribe(SignalRClient client) async {
    try {
      if (!isCurrent ||
          !identical(_client, client) ||
          !client.isConnected ||
          (!canReadTranscript && !canUseCopilot)) {
        return;
      }

      await client.invoke('WatchMeeting', arguments: [meetingId]);

      if (isCurrent &&
          identical(_client, client) &&
          client.isConnected &&
          (canReadTranscript || canUseCopilot)) {
        connected = true;
        _emit();
        await refresh();
      }
    } catch (_) {
      if (identical(_client, client)) {
        await _stopRealtime();
        _emit();
      }
    }
  }

  Future<void> refresh() async {
    if (!isCurrent) return;

    _pending = true;

    if (_refreshing || _acting) return;

    _refreshing = true;
    var activeRepository = _repository;

    try {
      while (_pending && isCurrent && !_acting) {
        _pending = false;
        error = null;
        notice = null;

        activeRepository = _repository;
        final access = await activeRepository.capabilities(meetingId);

        if (!_isCurrentRepository(activeRepository)) continue;

        capabilities = access;

        if (!access.canReadTranscript) {
          _segments.clear();
          _after = 0;
        }

        if (!access.canUseCopilot) {
          _clearQuestionState();
          suggestions = [];
          answer = null;
          isBusy = false;
        }

        _emit();

        if (!_isCurrentRepository(activeRepository)) continue;
        // Both endpoints have their own authorization. A large transcript must
        // not delay the first card or a live update. If either read fails,
        // revoke the view immediately, then drain its sibling before reloading.
        Future<void> read(Future<void> Function() load) async {
          try {
            await load();
          } catch (_) {
            if (_isCurrentRepository(activeRepository)) {
              capabilities = null;
              _clearProtectedData();
              _emit();
            }
            rethrow;
          }
        }

        await Future.wait<void>([
          if (access.canReadTranscript) read(_loadTranscript),
          if (access.canUseCopilot) read(_loadCopilot),
        ]);
      }
    } catch (failure) {
      if (_isCurrentRepository(activeRepository)) {
        capabilities = null;
        _clearProtectedData();

        error = failure is LiveMeetingException
            ? failure.message
            : 'Meeting intelligence could not be verified.';
      }
    } finally {
      _refreshing = false;
      loading = false;
      _emit();
      // A replacement arriving during a failed old request must still load.
      if (_pending && isCurrent && !_acting) unawaited(refresh());
    }
  }

  Future<void> _loadTranscript() async {
    final repository = _repository;
    var hasMore = true;
    var pages = 0;

    while (hasMore &&
        _isCurrentRepository(repository) &&
        canReadTranscript &&
        pages < 10) {
      pages++;

      final result = await repository.transcript(meetingId, after: _after);

      if (!_isCurrentRepository(repository) || !canReadTranscript) return;

      final items = result['items'];
      final next = result['nextAfter'];
      final more = result['hasMore'];

      if (items is! List || next is! int || more is! bool) {
        throw const FormatException('Invalid transcript page.');
      }

      final incoming = <int, Map<String, dynamic>>{};
      var last = _after;

      for (final item in items) {
        if (item is! Map ||
            item['sequenceNumber'] is! int ||
            item['text'] is! String ||
            item['displayName'] is! String ||
            item['startOffsetMs'] is! int ||
            item['endOffsetMs'] is! int) {
          throw const FormatException('Invalid transcript segment.');
        }

        final sequence = item['sequenceNumber'] as int;

        if (sequence <= last ||
            item['startOffsetMs'] < 0 ||
            item['endOffsetMs'] < item['startOffsetMs']) {
          throw const FormatException('Invalid transcript ordering.');
        }

        incoming[sequence] = Map<String, dynamic>.from(item);
        last = sequence;
      }

      if (next < last || next < _after || (more && next == _after)) {
        throw const FormatException('Invalid transcript cursor.');
      }

      _segments.addAll(incoming);
      _after = next;
      hasMore = more;

      _emit();
    }

    if (hasMore && _isCurrentRepository(repository) && canReadTranscript) {
      _pending = true;
    }
  }

  List<Map<String, dynamic>> _parseSuggestions(Object? data) {
    if (data is! List) {
      throw const FormatException('Invalid suggestions.');
    }

    return data
        .map((item) {
          if (item is! Map ||
              item['id'] is! String ||
              item['kind'] is! String ||
              item['text'] is! String ||
              item['done'] is! bool) {
            throw const FormatException('Invalid suggestion.');
          }

          return Map<String, dynamic>.from(item);
        })
        .toList(growable: false);
  }

  void _checkEvidenceScope(Map response) {
    final scope = response['evidenceScopeId'] as String?;
    if (_evidenceScopeId != scope) {
      _clearQuestionState();
      answer = null;
      suggestions = [];
      _evidenceScopeId = scope;
    }
  }

  Future<void> _loadCopilot() async {
    final repository = _repository;
    final data = await repository.copilot(meetingId);

    if (!_isCurrentRepository(repository) || !canUseCopilot) return;

    if (data['meetingId'] != meetingId || data['isBusy'] is! bool) {
      throw const FormatException('Invalid copilot state.');
    }

    final received = data['transcriptSequence'];
    final analyzed = data['analyzedSequence'];
    if (received is! int ||
        analyzed is! int ||
        received < 0 ||
        analyzed < 0 ||
        analyzed > received) {
      throw const FormatException('Invalid analysis progress.');
    }
    transcriptSequence = received;
    analyzedSequence = analyzed;
    _checkEvidenceScope(data);
    suggestions = _parseSuggestions(data['suggestions']);
    isBusy = data['isBusy'] as bool;

    final operationId = data['recoveredAnswerOperationId'];

    if (operationId != null) {
      if (operationId is! String ||
          !RegExp(
            r'^[a-fA-F0-9]{8}-[a-fA-F0-9]{4}-'
            r'[a-fA-F0-9]{4}-[a-fA-F0-9]{4}-'
            r'[a-fA-F0-9]{12}$',
          ).hasMatch(operationId)) {
        throw const FormatException('Invalid recovered operation identity.');
      }

      final key = operationId.toLowerCase();
      if (!_recoveredOperations.contains(key)) {
        _emit();
        if (!_isCurrentRepository(repository) || !canUseCopilot) return;
        final recovered = await repository.recoveredAnswer(
          meetingId,
          operationId,
        );

        if (!_isCurrentRepository(repository) || !canUseCopilot) return;

        final rawAnswer = recovered['answer'];

        if (rawAnswer is Map && rawAnswer['text'] is String) {
          answer = Map<String, dynamic>.from(rawAnswer);
          _recoveredOperations.add(key);
        }
      }
    }
    // During rolling deploys old servers send these three notes as errors.
    final legacy = switch (data['error']) {
      'Previous question completed; refresh copilot.' => 'question_completed',
      'Previous AI session initialization recovered; retry action if needed.' =>
        'session_initialized',
      'Live analysis needs reconciliation.' => 'reconciling',
      _ => null,
    };
    notice = switch (data['notice'] ?? legacy) {
      'question_completed' =>
        'A previous question completed. Check the latest available answer.',
      'session_initialized' =>
        'The session is ready again. Retry your action if needed.',
      'reconciling' =>
        'Checking the previous request. Wait before sending again.',
      _ => null,
    };
    if (legacy == null && data['error'] != null && data['error'] != '') {
      error = 'Jarvis analysis reported an error.';
    }

    _emit();
  }

  Future<void> ask(String question) => _action(
    (repository) => repository.ask(meetingId, question),
    question: question,
  );

  Future<void> dismiss(String suggestionId) =>
      _action((repository) => repository.dismiss(meetingId, suggestionId));

  Future<void> wrapUp() =>
      _action((repository) => repository.wrapUp(meetingId));

  Future<void> _action(
    Future<Map> Function(LiveMeetingRepository) request, {
    String? question,
  }) async {
    if (!canUseCopilot || _acting || _refreshing || isBusy) {
      return;
    }

    if (question != null) {
      _lastAskedQuestion = question;
      _lastAskStatus = 'Sending question...';
      _lastAskResponseReceived = false;
    }
    _acting = true;
    error = null;

    _emit();

    String? actionError;
    final repository = _repository;

    try {
      final access = await repository.capabilities(meetingId);

      if (!_isCurrentRepository(repository)) return;

      capabilities = access;

      if (!access.canUseCopilot) {
        _clearProtectedData();
        return;
      }

      final result = await request(repository);

      if (!_isCurrentRepository(repository) || !canUseCopilot) return;

      _checkEvidenceScope(result);
      if (question != null) _lastAskedQuestion = question;
      suggestions = _parseSuggestions(result['suggestions']);

      final rawAnswer = result['answer'];

      if (rawAnswer != null) {
        if (rawAnswer is! Map || rawAnswer['text'] is! String) {
          throw const FormatException('Invalid Jarvis answer.');
        }

        answer = Map<String, dynamic>.from(rawAnswer);
      }
      if (question != null) {
        _lastAskResponseReceived = true;
        debugPrint(
          '[COPILOT-QA] ask response received; hasAnswer=${rawAnswer != null}',
        );
        _lastAskStatus = rawAnswer != null
            ? 'Answer received.'
            : 'Server returned no immediate answer. Refresh to check for updates.';
      }
      // Show a verified answer before starting the follow-up reads.
      _emit();
    } catch (failure) {
      if (question != null &&
          _isCurrentRepository(repository) &&
          canUseCopilot) {
        _lastAskStatus =
            'Request could not be confirmed. Your draft is retained.';
        debugPrint(
          '[COPILOT-QA] ask failed; status=${failure is LiveMeetingException ? failure.status : null}',
        );
      }
      if (_isCurrentRepository(repository)) {
        actionError = failure is LiveMeetingException
            ? failure.message
            : 'Jarvis action could not be confirmed.';
      }
    } finally {
      _acting = false;

      if (isCurrent) {
        await refresh();

        if (actionError != null && _isCurrentRepository(repository)) {
          error = actionError;
        }
      }

      _emit();
    }
  }

  Future<void> _stopRealtime() async {
    final client = _client;
    final subscription = _connection;

    _client = null;
    _connection = null;
    connected = false;

    await subscription?.cancel();

    if (client == null) return;

    try {
      if (client.isConnected) {
        await client.invoke('UnwatchMeeting', arguments: [meetingId]);
      }
    } catch (_) {
      // Disconnection still removes the subscription.
    } finally {
      try {
        await client.dispose();
      } catch (_) {
        // A failed old transport must not prevent a fresh read-only watch.
      }
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _accessTimer?.cancel();
    _accessTimer = null;

    CurrentUserService.instance.userNotifier.removeListener(_checkAccess);

    _permissions?.cancel();

    _clearProtectedData();
    capabilities = null;

    _recoveredOperations.clear();
    _repository.dispose();

    unawaited(_stopRealtime());

    super.dispose();
  }
}
