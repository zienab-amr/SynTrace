import '../controllers/meeting_access_controller.dart';
import 'package:syntrace/shared/widgets/workspace_status_view.dart';
import '../widgets/lobby/lobby_media_preview.dart';
import 'meeting_finalization_screen.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:syntrace/core/permissions/permission_runtime.dart';
import 'package:syntrace/core/services/current_user_service.dart';

import '../../data/models/live_meeting_room.dart';
import '../../data/models/live_meeting_capabilities.dart';
import '../../data/repositories/live_meeting_repository.dart';
import 'live_meeting_call_screen.dart';

class MeetingLobbyScreen extends StatefulWidget {
  const MeetingLobbyScreen({
    super.key,
    required this.meetingId,
    required this.projectId,
  });

  final String meetingId;
  final String projectId;

  @override
  State<MeetingLobbyScreen> createState() => _MeetingLobbyScreenState();
}

class _MeetingLobbyScreenState extends State<MeetingLobbyScreen>
    with WidgetsBindingObserver {
  late LiveMeetingRepository _repository;
  final _accessController = MeetingAccessController();
  bool _recovering = false;

  Future<void> _restoreAccess() async {
    if (_recovering || _busy || _preview.busy) return;

    setState(() => _recovering = true);

    try {
      await _preview.release();

      final replacement = await _accessController.recover();

      if (!mounted) {
        replacement?.dispose();
        return;
      }

      if (replacement == null || !_accessController.sameSession) {
        replacement?.dispose();

        setState(() {
          _error = 'Meeting access could not be verified.';
        });

        return;
      }

      _repository.dispose();
      _repository = replacement;

      setState(() {
        _revoked = false;
        _room = null;
        _capabilities = null;
        _consent = null;
        _error = null;
      });

      await _refresh();
    } catch (_) {
      if (mounted) {
        setState(() {
          _error = 'Unable to restore meeting access.';
        });
      }
    } finally {
      if (mounted) {
        setState(() => _recovering = false);
      }
    }
  }

  StreamSubscription<dynamic>? _permissionSubscription;

  LiveMeetingRoom? _room;
  LiveMeetingCapabilities? _capabilities;

  final _preview = LobbyMediaPreviewController();
  bool? _consent;
  bool _busy = false;
  bool _revoked = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);

    _repository = LiveMeetingRepository();
    _preview.addListener(_previewChanged);

    CurrentUserService.instance.userNotifier.addListener(_checkAccess);

    _permissionSubscription = PermissionRuntime.instance.cubit.stream.listen(
      (_) => _checkAccess(),
    );

    _refresh();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!mounted || _revoked) return;

    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached ||
        state == AppLifecycleState.hidden) {
      _releasePreview();
    } else if (state == AppLifecycleState.resumed) {
      _checkAccess();

      if (!_revoked && ModalRoute.of(context)?.isCurrent == true) {
        unawaited(_refresh());
      }
    }
  }

  void _releasePreview() {
    unawaited(
      _preview.release().catchError((Object _) {
        debugPrint('Lobby preview cleanup unavailable.');
      }),
    );
  }

  void _previewChanged() {
    if (mounted) setState(() {});
  }

  void _checkAccess() {
    if (!mounted || _revoked) return;

    if (!_repository.isCurrent) {
      _repository.dispose();
      _releasePreview();

      setState(() {
        _revoked = true;
        _room = null;
        _capabilities = null;
        _error = 'Meeting access changed. Reopen this screen.';
      });
    }
  }

  Future<void> _readState() async {
    final room = await _repository.get(widget.meetingId);

    if (room.projectId != widget.projectId) {
      throw const FormatException('Meeting project mismatch.');
    }

    final capabilities = await _repository.capabilities(widget.meetingId);

    if (capabilities.isHost != room.isHost) {
      throw const FormatException('Meeting authority changed.');
    }

    if (!mounted || !_repository.isCurrent) return;

    setState(() {
      _room = room;
      _capabilities = capabilities;
    });
  }

  Future<void> _refresh() async {
    if (_busy || _revoked) return;

    setState(() {
      _busy = true;
      _error = null;
    });

    try {
      await _readState();
    } catch (error) {
      _showError(error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _showError(Object error) {
    if (!mounted) return;

    setState(() {
      _error = error is LiveMeetingException
          ? error.message
          : 'Meeting state could not be confirmed.';
    });
  }

  Future<void> _enter() async {
    if (_busy ||
        _preview.busy ||
        _revoked ||
        _consent == null ||
        !_repository.isCurrent) {
      return;
    }

    setState(() {
      _busy = true;
      _error = null;
    });

    try {
      await _readState();

      if (!mounted || !_repository.isCurrent) return;

      final room = _room;

      if (room == null) return;

      if (room.canStart && _capabilities?.isHost == true) {
        await _repository.start(room.id);
        await _readState();
      }

      if (!mounted || !_repository.isCurrent) return;

      if (_room?.isActive != true || _capabilities?.canJoin != true) {
        throw const LiveMeetingException(
          'The meeting is not available for joining.',
        );
      }

      final credentials = await _repository.join(
        room.id,
        transcriptionConsent: _consent,
      );

      if (!mounted || !_repository.isCurrent) return;

      final camera = _preview.cameraEnabled;
      final microphone = _preview.microphoneEnabled;
      await _preview.release();
      if (!mounted || !_repository.isCurrent) return;

      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => LiveMeetingCallScreen(
            credentials: credentials,
            meeting: _room!,
            initialCamera: camera,
            initialMicrophone: microphone,
          ),
        ),
      );

      if (mounted && _repository.isCurrent) {
        await _readState();
      }
    } catch (error) {
      _showError(error);

      if (_repository.isCurrent) {
        try {
          await _readState();
        } catch (_) {
          // Keep the original action failure visible.
        }
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _cancel() async {
    if (_busy ||
        _revoked ||
        _room?.canCancel != true ||
        _capabilities?.isHost != true) {
      return;
    }

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Cancel meeting?'),
        content: const Text('Participants will no longer be able to join.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Keep meeting'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Cancel meeting'),
          ),
        ],
      ),
    );

    if (!mounted || confirmed != true || !_repository.isCurrent) {
      return;
    }

    setState(() => _busy = true);

    try {
      await _repository.cancel(widget.meetingId);
      await _readState();
    } catch (error) {
      _showError(error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    CurrentUserService.instance.userNotifier.removeListener(_checkAccess);

    _permissionSubscription?.cancel();
    _preview.removeListener(_previewChanged);
    _preview.dispose();
    _repository.dispose();

    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final room = _room;
    final capabilities = _capabilities;
    final theme = Theme.of(context);

    final canEnter =
        !_busy &&
        !_preview.busy &&
        !_revoked &&
        _consent != null &&
        room != null &&
        ((room.canStart && capabilities?.isHost == true) ||
            (room.isActive && capabilities?.canJoin == true));

    return Scaffold(
      appBar: AppBar(
        title: const Text('Meeting lobby'),
        actions: [
          IconButton(
            tooltip: 'Refresh meeting',
            onPressed: _busy || _recovering
                ? null
                : _revoked
                ? _restoreAccess
                : _refresh,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: SafeArea(
        child: _recovering || (_busy && room == null && !_revoked)
            ? const Center(child: CircularProgressIndicator())
            : _revoked || (room == null && _error != null)
            ? WorkspaceStatusView(
                title: _revoked
                    ? 'Meeting access needs verification'
                    : 'Unable to open meeting',
                message: _revoked
                    ? 'Verify your workspace permissions to continue.'
                    : 'We could not retrieve this meeting.',
                details: _error,
                icon: _revoked
                    ? Icons.shield_outlined
                    : Icons.video_camera_front_outlined,
                actionLabel: _revoked ? 'Restore access' : 'Try again',
                onRetry: _revoked
                    ? (_accessController.sameSession ? _restoreAccess : null)
                    : _refresh,
              )
            : Center(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(20),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 640),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Container(
                          padding: const EdgeInsets.all(24),
                          decoration: BoxDecoration(
                            color: theme.colorScheme.surfaceContainer,
                            borderRadius: BorderRadius.circular(24),
                          ),
                          child: Column(
                            children: [
                              Icon(
                                Icons.video_camera_front_outlined,
                                size: 72,
                                color: theme.colorScheme.primary,
                              ),
                              const SizedBox(height: 16),
                              Text(
                                room?.title ?? 'Preparing meeting',
                                textAlign: TextAlign.center,
                                style: theme.textTheme.headlineSmall,
                              ),
                              const SizedBox(height: 8),
                              Text(room?.status.name ?? 'Loading'),
                              const SizedBox(height: 16),
                              if (!_revoked && room != null && !room.isTerminal)
                                LobbyMediaPreview(
                                  controller: _preview,
                                  enabled: !_busy,
                                ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 24),
                        if (!_revoked && room != null) ...[
                          Text(
                            'Transcription consent',
                            style: theme.textTheme.titleLarge,
                          ),
                          const SizedBox(height: 8),
                          const Text(
                            'Allow your spoken audio to be converted '
                            'to text and analyzed by Jarvis. You can '
                            'join without granting consent.',
                          ),
                          const SizedBox(height: 16),
                          Wrap(
                            spacing: 10,
                            runSpacing: 8,
                            children: [
                              ChoiceChip(
                                label: const Text('I agree'),
                                selected: _consent == true,
                                onSelected: _busy
                                    ? null
                                    : (_) => setState(() => _consent = true),
                              ),
                              ChoiceChip(
                                label: const Text('Join without consent'),
                                selected: _consent == false,
                                onSelected: _busy
                                    ? null
                                    : (_) => setState(() => _consent = false),
                              ),
                            ],
                          ),
                          const SizedBox(height: 24),
                          FilledButton.icon(
                            onPressed: canEnter ? _enter : null,
                            icon: const Icon(Icons.video_call),
                            label: Text(
                              room.canStart
                                  ? 'Start and join meeting'
                                  : 'Join meeting',
                            ),
                          ),
                          if (room.canCancel && capabilities?.isHost == true)
                            TextButton(
                              onPressed: _busy ? null : _cancel,
                              child: const Text('Cancel meeting'),
                            ),
                        ],
                        if (!_revoked &&
                            _repository.isCurrent &&
                            room?.status == LiveMeetingStatus.ended)
                          FilledButton.icon(
                            onPressed: _busy
                                ? null
                                : () => Navigator.of(context).push(
                                    MaterialPageRoute<void>(
                                      builder: (_) => MeetingFinalizationScreen(
                                        meetingId: widget.meetingId,
                                      ),
                                    ),
                                  ),
                            icon: const Icon(Icons.fact_check_outlined),
                            label: const Text('View meeting analysis'),
                          ),
                        if (_busy)
                          const Padding(
                            padding: EdgeInsets.all(12),
                            child: LinearProgressIndicator(),
                          ),
                        if (_error != null)
                          Padding(
                            padding: const EdgeInsets.all(12),
                            child: Text(
                              _error!,
                              style: TextStyle(color: theme.colorScheme.error),
                            ),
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
