import 'package:syntrace/shared/widgets/layouts/app_page_scaffold.dart';
import 'package:go_router/go_router.dart';
import 'package:syntrace/core/router/routes.dart';
import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:syntrace/core/permissions/permission_runtime.dart';
import 'package:syntrace/core/realtime/signalr_client.dart';
import 'package:syntrace/core/realtime/signalr_config.dart';
import 'package:syntrace/core/realtime/signalr_connection_state.dart';
import 'package:syntrace/core/services/current_user_service.dart';
import 'package:syntrace/features/meetings/presentation/screens/meeting_contract_screen.dart';
import 'package:syntrace/features/meetings/data/repositories/meeting_contract_repository.dart';

import '../../data/models/meeting_finalization_state.dart';
import '../controllers/meeting_finalization_poll.dart';
import '../../data/repositories/live_meeting_repository.dart';

class MeetingFinalizationScreen extends StatefulWidget {
  const MeetingFinalizationScreen({
    super.key,
    required this.meetingId,
    this.projectId,
  });
  final String meetingId;
  final String? projectId;
  @override
  State<MeetingFinalizationScreen> createState() =>
      _MeetingFinalizationScreenState();
}

class _MeetingFinalizationScreenState extends State<MeetingFinalizationScreen> {
  late final LiveMeetingRepository _repository;
  StreamSubscription<dynamic>? _permissions;
  StreamSubscription<dynamic>? _connection;
  SignalRClient? _client;
  late final _poll = MeetingFinalizationPoll(_load);
  MeetingFinalizationState? _state;
  String? _error;
  bool _busy = false;
  bool _pending = false;
  bool _revoked = false;
  bool _watching = false;
  Object? _subscriptionAttempt;
  bool _opening = false;
  bool _disposed = false;

  bool get _current =>
      mounted && !_disposed && !_revoked && _repository.isCurrent;
  bool get _canReview =>
      _current &&
      _state?.ready == true &&
      MeetingContractRepository.enabled &&
      PermissionRuntime.instance.cubit.allows('Meetings.ReadPending');

  @override
  void initState() {
    super.initState();
    _repository = LiveMeetingRepository();
    CurrentUserService.instance.userNotifier.addListener(_checkAccess);
    _permissions = PermissionRuntime.instance.cubit.stream.listen(
      (_) => _checkAccess(),
    );
    unawaited(_load());
  }

  void _checkAccess() {
    if (_disposed || _revoked || !mounted) return;
    if (!_repository.isCurrent) {
      _revoke();
    } else {
      // Revalidate the server's private host/project authorization.
      unawaited(_load());
    }
  }

  void _revoke() {
    if (_disposed || _revoked || !mounted) return;
    _poll.cancel();
    _repository.dispose();
    setState(() {
      _revoked = true;
      _state = null;
      _busy = false;
      _error = 'Meeting analysis access is unavailable.';
    });
    unawaited(_stopRealtime());
  }

  Future<void> _startRealtime() async {
    if (!_current || _client != null || _state?.shouldPoll != true) return;
    final client = SignalRClient(url: SignalRConfig.projectStatusUrl);
    _client = client;
    client.on('meetingRoomChanged', (args) {
      if (!_current ||
          !identical(client, _client) ||
          !_watching ||
          args == null ||
          args.isEmpty) {
        return;
      }
      final payload = args.first;
      if (payload is Map && payload['meetingId'] == widget.meetingId) {
        unawaited(_load());
      }
    });
    _connection = client.states.listen((state) {
      if (!_current || !identical(client, _client)) return;
      if (state == SignalRConnectionState.connected) {
        unawaited(_subscribe(client));
      } else {
        _subscriptionAttempt = null;
        final wasWatching = _watching;
        if (wasWatching) setState(() => _watching = false);
        if (state == SignalRConnectionState.failed ||
            state == SignalRConnectionState.disconnected) {
          unawaited(_stopRealtime());
        }
        if (wasWatching && !_busy && _state?.shouldPoll == true) {
          _poll.schedule(watching: false);
        }
      }
    });
    try {
      await client.connect();
    } catch (_) {
      // HTTP polling remains the fallback; no AI operation is replayed.
      if (_current && identical(_client, client)) await _stopRealtime();
    }
  }

  Future<void> _subscribe(SignalRClient client) async {
    if (!_current ||
        !identical(client, _client) ||
        _subscriptionAttempt != null ||
        _watching ||
        !client.isConnected) {
      return;
    }
    final attempt = Object();
    _subscriptionAttempt = attempt;
    try {
      await client.invoke('WatchMeeting', arguments: [widget.meetingId]);
      if (!_current ||
          !identical(attempt, _subscriptionAttempt) ||
          !identical(client, _client) ||
          !client.isConnected) {
        return;
      }
      setState(() => _watching = true);
      unawaited(_load());
    } catch (_) {
      if (_current && identical(attempt, _subscriptionAttempt)) {
        await _stopRealtime();
      }
    } finally {
      if (identical(attempt, _subscriptionAttempt)) _subscriptionAttempt = null;
    }
  }

  Future<void> _stopRealtime() async {
    final client = _client;
    final connection = _connection;
    _subscriptionAttempt = null;
    _client = null;
    _connection = null;
    _watching = false;
    await connection?.cancel();
    if (client == null) return;
    try {
      if (client.isConnected) {
        await client.invoke('UnwatchMeeting', arguments: [widget.meetingId]);
      }
    } catch (_) {
      // Disconnect also removes the server subscription.
    } finally {
      await client.dispose();
    }
  }

  Future<void> _load() async {
    if (!_current) return;
    if (_busy) {
      _pending = true;
      return;
    }
    _poll.cancel();
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final raw = await _repository.finalization(widget.meetingId);
      if (!_current) return;
      final next = MeetingFinalizationState.fromJson(raw, widget.meetingId);
      setState(() {
        _state = next;
        // Backend error is shown only to the authorized host. Do not log it.
        final reason = raw['error'];
        _error = reason is String && reason.trim().isNotEmpty
            ? 'Analysis could not be completed yet. Refresh to check its status.'
            : null;
      });
      if (next.shouldPoll) {
        unawaited(_startRealtime());
      } else {
        unawaited(_stopRealtime());
      }
    } catch (failure) {
      if (!_current) return;
      if (failure is LiveMeetingException &&
          [401, 403, 404].contains(failure.status)) {
        _revoke();
        return;
      }
      setState(() {
        _state = null;
        _error = 'Unable to verify analysis status. Retry to refresh.';
      });
    } finally {
      if (_current) {
        setState(() => _busy = false);
        if (_pending) {
          _pending = false;
          unawaited(_load());
        } else if (_state == null || _state!.shouldPoll) {
          _poll.schedule(watching: _watching, failedRead: _state == null);
        }
      }
    }
  }

  Future<void> _openReview() async {
    if (!_canReview || _opening || _busy) return;
    setState(() => _opening = true);
    try {
      // The source ID can disappear after an authorization change.
      final raw = await _repository.finalization(widget.meetingId);
      if (!mounted || !_current) return;
      final verified = MeetingFinalizationState.fromJson(raw, widget.meetingId);
      setState(() => _state = verified);
      if (verified.shouldPoll) {
        _poll.schedule(watching: _watching);
        unawaited(_startRealtime());
        return;
      }
      if (!_canReview || verified.analysisSourceId == null) return;
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => MeetingContractScreen(
            initialMeetingId: verified.analysisSourceId,
            access: PermissionRuntime.instance.cubit.state,
          ),
        ),
      );
    } catch (failure) {
      if (!_current) return;
      if (failure is LiveMeetingException &&
          [401, 403, 404].contains(failure.status)) {
        _revoke();
      } else {
        setState(() {
          _state = null;
          _error = 'Review access could not be verified.';
        });
        _poll.schedule(watching: false, failedRead: true);
      }
    } finally {
      if (mounted && !_disposed) setState(() => _opening = false);
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _poll.cancel();
    CurrentUserService.instance.userNotifier.removeListener(_checkAccess);
    _permissions?.cancel();
    _repository.dispose();
    unawaited(_stopRealtime());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final state = _current ? _state : null;
    return WorkspaceDetailScaffold(
      appBar: AppBar(title: const Text('Meeting summary')),
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            padding: EdgeInsets.all(MediaQuery.sizeOf(context).width < 600 ? 14 : 24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 560),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Icon(
                    state?.ready == true
                        ? Icons.fact_check_outlined
                        : state?.failed == true
                        ? Icons.error_outline
                        : Icons.auto_awesome,
                    size: 64,
                    color: theme.colorScheme.primary,
                  ),
                  const SizedBox(height: 20),
                  Text(
                    _revoked
                        ? 'Meeting ended • analysis access unavailable'
                        : state?.title ??
                              (_error == null
                                  ? 'Checking meeting status'
                                  : 'Analysis status unconfirmed'),
                    textAlign: TextAlign.center,
                    style: theme.textTheme.headlineSmall,
                  ),
                  const SizedBox(height: 12),
                  if (state != null)
                    Text(
                      '${state.transcriptSequence} transcript segments • ${state.processingStatus.name}',
                      textAlign: TextAlign.center,
                    ),
                  if (_busy || state?.isBusy == true)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 16),
                      child: LinearProgressIndicator(),
                    ),
                  if (state?.captureIncomplete == true)
                    const Card(
                      child: Padding(
                        padding: EdgeInsets.all(16),
                        child: Text(
                          'Transcript capture may be incomplete. Review the evidence before approving requirements.',
                        ),
                      ),
                    ),
                  if (state?.failed == true)
                    const Padding(
                      padding: EdgeInsets.all(12),
                      child: Text(
                        'Analysis failure does not delete the stored transcript.',
                      ),
                    ),
                  if (_error != null)
                    Padding(
                      padding: const EdgeInsets.all(12),
                      child: Text(
                        _error!,
                        textAlign: TextAlign.center,
                        style: TextStyle(color: theme.colorScheme.error),
                      ),
                    ),
                  if (!_revoked) ...[
                    if (state?.shouldPoll == true)
                      Text(
                        _watching
                            ? 'Live updates connected'
                            : 'Checking status periodically',
                        textAlign: TextAlign.center,
                      ),
                    const SizedBox(height: 12),
                    OutlinedButton.icon(
                      onPressed: _busy || _opening ? null : _load,
                      icon: const Icon(Icons.refresh),
                      label: const Text('Refresh status'),
                    ),
                    if (_canReview)
                      FilledButton.icon(
                        onPressed: _busy || _opening ? null : _openReview,
                        icon: const Icon(Icons.fact_check),
                        label: const Text('Open meeting review'),
                      ),
                    if (state?.ready == true && !_canReview)
                      const Text(
                        'Meeting review is unavailable.',
                        textAlign: TextAlign.center,
                      ),
                  ],
                  TextButton(
                    onPressed: () {
                      final projectId = widget.projectId;
                      if (projectId == null || projectId.isEmpty) {
                        Navigator.pop(context);
                      } else {
                        context.go(AppRoutes.projectLiveMeetings(projectId));
                      }
                    },
                    child: const Text('Back to meetings'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
