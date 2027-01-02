import 'package:syntrace/shared/widgets/layouts/app_page_scaffold.dart';
import '../widgets/lobby/meeting_consent_card.dart';
import '../controllers/meeting_access_controller.dart';
import 'package:syntrace/shared/widgets/workspace_status_view.dart';
import '../widgets/lobby/lobby_media_preview.dart';
import 'meeting_finalization_screen.dart';
import 'dart:async';

import 'package:material_ui/material_ui.dart';
import '../widgets/lobby/meeting_lobby_layout.dart';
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
        _consent = null;
        _error = 'Meeting access needs verification.';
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
    if (!mounted || _revoked) return;
    _releasePreview();
    setState(() {
      _room = null;
      _capabilities = null;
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

    final host = MeetingSessionHost.of(context);
    if (!host.reserve()) {
      host.restore();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Leave the current meeting before joining another.'),
        ),
      );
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

      await host.begin(
        Navigator.of(context, rootNavigator: true),
        MeetingSession(
          credentials: credentials,
          meeting: _room!,
          initialCamera: camera,
          initialMicrophone: microphone,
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
      host.releaseReservation();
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
    final current = _repository.isCurrent && !_revoked;
    final canParticipate =
        current &&
        room != null &&
        ((room.canStart && capabilities?.isHost == true) ||
            (room.isActive && capabilities?.canJoin == true));
    final canEnter =
        canParticipate &&
        !_busy &&
        !_preview.busy &&
        !_recovering &&
        _consent != null;
    final canCancel =
        current && room?.canCancel == true && capabilities?.isHost == true;
    final canAnalyze = current && room?.status == LiveMeetingStatus.ended;
    final status = switch (room?.status) {
      LiveMeetingStatus.created => 'Not started',
      LiveMeetingStatus.starting => 'Starting',
      LiveMeetingStatus.active => 'In progress',
      LiveMeetingStatus.ending => 'Ending',
      LiveMeetingStatus.ended => 'Ended',
      LiveMeetingStatus.cancelled => 'Cancelled',
      LiveMeetingStatus.failed => 'Unavailable',
      null => 'Checking status',
    };
    return WorkspaceDetailScaffold(
      appBar: AppBar(
        title: const Text('Meeting lobby'),
        actions: [
          IconButton(
            tooltip: 'Refresh meeting',
            onPressed: _busy || _recovering
                ? null
                : !current
                ? _restoreAccess
                : _refresh,
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: SafeArea(
        child: _recovering || (_busy && room == null && current)
            ? const Center(child: CircularProgressIndicator())
            : !current || room == null
            ? WorkspaceStatusView(
                title: !current
                    ? 'Meeting access needs verification'
                    : 'Unable to open meeting',
                message: !current
                    ? 'Verify your workspace permissions to continue.'
                    : 'We could not retrieve this meeting.',
                details: _error,
                icon: !current
                    ? Icons.shield_outlined
                    : Icons.video_camera_front_outlined,
                actionLabel: !current ? 'Restore access' : 'Try again',
                onRetry: !current
                    ? (_accessController.sameSession ? _restoreAccess : null)
                    : _refresh,
              )
            : MeetingLobbyLayout(
                title: room.title,
                status: status,
                description: canParticipate
                    ? 'Check your devices and choose your transcription preference before joining.'
                    : canAnalyze
                    ? 'This meeting has ended. Open its analysis to check the available outcomes.'
                    : 'Joining is not available in the current meeting state.',
                preview: canParticipate
                    ? LobbyMediaPreview(
                        controller: _preview,
                        enabled: !_busy && !_recovering && current,
                      )
                    : null,
                consent: canParticipate
                    ? MeetingConsentCard(
                        value: _consent,
                        onChanged:
                            _busy || _recovering || !_repository.isCurrent
                            ? null
                            : (value) => setState(() => _consent = value),
                      )
                    : null,
                primaryLabel: canParticipate
                    ? (room.canStart
                          ? 'Start and join meeting'
                          : 'Join meeting')
                    : canAnalyze
                    ? 'View meeting analysis'
                    : null,
                onPrimary: canEnter
                    ? _enter
                    : canAnalyze && !_busy
                    ? () {
                        if (!_repository.isCurrent || _revoked) return;
                        Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => MeetingFinalizationScreen(
                              meetingId: widget.meetingId,
                              projectId: _room?.projectId,
                            ),
                          ),
                        );
                      }
                    : null,
                onCancel: canCancel ? _cancel : null,
                busy: _busy,
                error: _error,
              ),
      ),
    );
  }
}
