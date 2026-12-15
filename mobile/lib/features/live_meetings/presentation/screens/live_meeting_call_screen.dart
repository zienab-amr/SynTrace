import '../widgets/call/meeting_participant_grid.dart';
import '../widgets/call/meeting_controls_bar.dart';
import '../controllers/meeting_screen_share_controller.dart';
import '../controllers/meeting_lifecycle_controller.dart';
import '../widgets/call/live_participant_tile.dart';
import '../widgets/call/meeting_call_header.dart';
import '../widgets/call/meeting_connection_view.dart';
import '../widgets/participants/meeting_participants_panel.dart';
import 'meeting_finalization_screen.dart';

import '../widgets/invitations/meeting_invitations_panel.dart';
import 'package:flutter/foundation.dart';
import '../cubit/meeting_intelligence_controller.dart';
import '../widgets/copilot/meeting_intelligence_panel.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:livekit_client/livekit_client.dart' as lk;
import 'package:syntrace/core/permissions/permission_runtime.dart';
import 'package:syntrace/core/services/current_user_service.dart';

import '../../data/models/live_meeting_room.dart';
import '../../data/models/live_meeting_credentials.dart';
import '../../data/repositories/live_meeting_repository.dart';

class LiveMeetingCallScreen extends StatefulWidget {
  const LiveMeetingCallScreen({
    super.key,
    required this.credentials,
    required this.meeting,
    this.initialCamera = false,
    this.initialMicrophone = false,
  });

  final LiveMeetingCredentials credentials;
  final LiveMeetingRoom meeting;
  final bool initialCamera;
  final bool initialMicrophone;

  @override
  State<LiveMeetingCallScreen> createState() => _LiveMeetingCallScreenState();
}

class _LiveMeetingCallScreenState extends State<LiveMeetingCallScreen>
    with WidgetsBindingObserver {
  final lk.Room _room = lk.Room();
  final _lifecycle = MeetingLifecycleController();
  final _screenShare = MeetingScreenShareController();

  int _mediaEpoch = 0;

  Future<void> _stopCapture() async {
    _mediaEpoch++;
    final local = _room.localParticipant;
    final tracks = <lk.LocalTrack>{
      if (local != null)
        for (final pub in local.trackPublications.values)
          if (pub.track case final lk.LocalTrack track) track,
    };
    final owned = _screenShare.display;
    await Future.wait([
      _screenShare.cancelCapture(),
      for (final track in tracks)
        if (!identical(track, owned))
          MeetingScreenShareController.stopLocalCapture(track),
    ]);
    await _releaseScreenShareService();
  }

  Future<void> _disconnectMeeting() {
    return _lifecycle.disconnect(
      disconnectRoom: () async {
        try {
          await _stopCapture();
        } finally {
          await _room.disconnect();
        }
        debugPrint('[MEETING-QA] LiveKit disconnect completed');
      },
      releaseMedia: _releaseScreenShareService,
    );
  }

  Future<void> _releaseScreenShareService() async {
    try {
      await _screenShare.releaseService();
    } catch (_) {
      debugPrint('Screen sharing service cleanup unavailable.');
    }
  }

  late final lk.EventsListener<lk.RoomEvent> _roomEvents;

  Timer? _statusTimer;
  bool _initialMediaApplied = false;
  bool _reconciling = false;
  bool _sdkReconnecting = false;
  bool _intentionalDisconnect = false;
  bool _navigatingAway = false;
  bool _localExitRequested = false;
  bool _leaveNotificationStarted = false;
  String? _exitMessage;

  late final LiveMeetingRepository _repository;

  late LiveMeetingRoom _meeting;
  late final MeetingIntelligenceController _intelligence;

  bool _showIntelligence = false;
  bool _frontCamera = true;
  bool _sharing = false;
  bool _consentBusy = false;
  late bool _consent;

  StreamSubscription<dynamic>? _permissionSubscription;

  bool _connecting = true;
  bool _connected = false;
  bool _closing = false;
  bool _mediaBusy = false;
  bool _revoked = false;
  bool _mic = false;
  bool _camera = false;

  String? _error;

  MeetingConnectionPhase get _connectionPhase {
    if (_localExitRequested) {
      return MeetingConnectionPhase.disconnected;
    }
    if (_revoked || !_repository.isCurrent) {
      return MeetingConnectionPhase.restricted;
    }
    if (_sdkReconnecting) {
      return MeetingConnectionPhase.reconnecting;
    }
    if (_connecting) {
      return MeetingConnectionPhase.connecting;
    }
    return _connected
        ? MeetingConnectionPhase.connected
        : MeetingConnectionPhase.disconnected;
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);

    _meeting = widget.meeting;
    _consent = widget.credentials.transcriptionConsent;

    _intelligence = MeetingIntelligenceController(meetingId: _meeting.id);

    unawaited(_intelligence.initialize());
    _repository = LiveMeetingRepository();

    _room.addListener(_onRoomChanged);
    _bindRoomEvents();

    CurrentUserService.instance.userNotifier.addListener(_checkAccess);

    _permissionSubscription = PermissionRuntime.instance.cubit.stream.listen(
      (_) => _checkAccess(),
    );

    _statusTimer = Timer.periodic(const Duration(seconds: 15), (_) {
      if (!_connecting && !_closing && !_revoked)
        unawaited(_reconcileMeeting());
    });
    _connect(widget.credentials);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!mounted || _closing || _revoked || _localExitRequested) return;

    if (state == AppLifecycleState.resumed) {
      _checkAccess();

      if (!_revoked && !_connecting) {
        unawaited(_reconcileMeeting());
      }
    }
  }

  void _checkAccess() {
    if (!_repository.isCurrent) _revokeAccess();
  }

  bool _accessDenied(Object failure) =>
      !_repository.isCurrent ||
      (failure is LiveMeetingException &&
          const [401, 403, 404].contains(failure.status));

  void _revokeAccess() {
    if (!mounted || _revoked) return;
    _intentionalDisconnect = true;
    _revoked = true;
    _sharing = _mic = _camera = _sdkReconnecting = false;
    _lifecycle.updateConnection(false);
    _intelligence.revoke();
    _repository.dispose();

    unawaited(
      _disconnectMeeting().catchError((Object error, StackTrace stack) {
        debugPrint('[MEETING-QA] Access cleanup failed: ${error.runtimeType}');
      }),
    );

    if (mounted) {
      setState(() {
        _connected = false;
        _error = 'Meeting access changed.';
      });
    }
  }

  void _bindRoomEvents() {
    _roomEvents = _room.createListener();

    // Participant notifications refresh a tile. Publication/subscription
    // events must also recompute the focused stage in the parent grid.
    _roomEvents.on<lk.LocalTrackPublishedEvent>((_) => _onRoomChanged());
    _roomEvents.on<lk.LocalTrackUnpublishedEvent>((event) {
      if (event.publication.source == lk.TrackSource.screenShareVideo) {
        unawaited(_releaseScreenShareService());
      }
      _onRoomChanged();
    });
    _roomEvents.on<lk.TrackSubscribedEvent>((_) => _onRoomChanged());
    _roomEvents.on<lk.TrackUnsubscribedEvent>((_) => _onRoomChanged());
    _roomEvents.on<lk.TrackMutedEvent>((_) => _onRoomChanged());
    _roomEvents.on<lk.TrackUnmutedEvent>((_) => _onRoomChanged());
    _roomEvents.on<lk.RoomReconnectingEvent>((event) {
      if (!mounted || _closing || _revoked || _localExitRequested) return;

      setState(() {
        _connected = false;
        _sdkReconnecting = true;
        _lifecycle.updateConnection(false);
        _error = 'Connection interrupted. Reconnecting...';
      });
    });

    _roomEvents.on<lk.RoomReconnectedEvent>((event) {
      if (!mounted || _closing || _revoked || _localExitRequested) return;

      if (!_repository.isCurrent) {
        _revokeAccess();
        return;
      }
      setState(() {
        _sdkReconnecting = false;
        _connected = true;
        _lifecycle.updateConnection(true);
        _error = null;
      });

      unawaited(_reconcileMeeting());
    });

    _roomEvents.on<lk.RoomDisconnectedEvent>((event) {
      unawaited(_stopCapture());
      if (!mounted || _closing || _revoked || _intentionalDisconnect) {
        return;
      }

      setState(() {
        _connected = false;
        _sdkReconnecting = false;
        _lifecycle.updateConnection(false);
        _mic = false;
        _camera = false;
        _sharing = false;
      });

      unawaited(_reconcileMeeting());
    });
  }

  Future<void> _reconcileMeeting() async {
    if (_localExitRequested ||
        _reconciling ||
        _closing ||
        _revoked ||
        !_repository.isCurrent ||
        !mounted) {
      return;
    }

    _reconciling = true;

    try {
      final latest = await _repository.get(_meeting.id);
      _checkAccess();
      if (!mounted || !_repository.isCurrent || _closing || _revoked) {
        return;
      }

      if (latest.id != _meeting.id || latest.projectId != _meeting.projectId) {
        throw const LiveMeetingException('Meeting scope changed.', status: 403);
      }

      setState(() => _meeting = latest);

      if (latest.isTerminal) {
        _intentionalDisconnect = true;
        await _disconnectMeeting();

        if (!mounted || _navigatingAway || _closing) return;

        setState(() {
          _connected = false;
          _mic = false;
          _camera = false;
          _sharing = false;
          _error = latest.status == LiveMeetingStatus.ended
              ? 'The meeting has ended.'
              : 'The meeting is no longer available.';
        });

        if (ModalRoute.of(context)?.isCurrent == true) {
          _navigatingAway = true;

          if (latest.status == LiveMeetingStatus.ended) {
            _openFinishedMeeting();
          } else {
            Navigator.pop(context);
          }
        }

        return;
      }

      final caps = await _repository.capabilities(_meeting.id);

      if (!mounted || !_repository.isCurrent || _closing) {
        return;
      }

      if (latest.isActive && !caps.canJoin) {
        _revokeAccess();
        return;
      }

      if (!mounted || _closing || _revoked || !_repository.isCurrent) {
        return;
      }

      await _intelligence.refresh();

      if (mounted &&
          !_closing &&
          !_revoked &&
          _repository.isCurrent &&
          !_connected &&
          !_sdkReconnecting) {
        setState(() {
          _error = 'Connection lost. Rejoin when ready.';
        });
      }
    } catch (failure) {
      if (_accessDenied(failure)) {
        _revokeAccess();
        return;
      }
      if (mounted && !_revoked && !_closing) {
        setState(() {
          _error =
              'Unable to verify meeting status. '
              'Check your connection and retry.';
        });
      }
    } finally {
      _reconciling = false;
    }
  }

  void _onRoomChanged() {
    if (_localExitRequested ||
        !mounted ||
        _revoked ||
        _closing ||
        _navigatingAway ||
        !_repository.isCurrent) {
      return;
    }

    setState(() {
      _connected = _room.connectionState == lk.ConnectionState.connected;
      _lifecycle.updateConnection(_connected);
      final local = _room.localParticipant;
      _mic = local?.isMicrophoneEnabled() ?? false;
      _camera = local?.isCameraEnabled() ?? false;
      _sharing =
          local?.videoTrackPublications.any(
            (p) =>
                p.source == lk.TrackSource.screenShareVideo &&
                !p.muted &&
                p.track != null,
          ) ??
          false;
    });
  }

  Future<void> _connect(LiveMeetingCredentials credentials) async {
    if (_localExitRequested || _closing || _revoked) {
      if (mounted) setState(() => _connecting = false);
      return;
    }

    try {
      if (!_repository.isCurrent ||
          credentials.meetingId != _meeting.id ||
          credentials.isExpired) {
        throw const LiveMeetingException(
          'Meeting credentials are no longer valid.',
        );
      }

      await _room.connect(
        credentials.serverUrl,
        credentials.participantToken,
        connectOptions: const lk.ConnectOptions(autoSubscribe: true),
      );

      if (!mounted ||
          !_repository.isCurrent ||
          _revoked ||
          _closing ||
          _localExitRequested) {
        await _disconnectMeeting();
        return;
      }

      _lifecycle.updateConnection(true);
      setState(() => _connected = true);
      if (!_initialMediaApplied) {
        _initialMediaApplied = true;
        if (widget.initialMicrophone && mounted && _repository.isCurrent) {
          await _toggleMedia(camera: false);
        }
        if (widget.initialCamera && mounted && _repository.isCurrent) {
          await _toggleMedia(camera: true);
        }
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _error = 'Unable to connect to the meeting.';
        });
      }
    } finally {
      if (mounted) {
        setState(() => _connecting = false);
      }
    }
  }

  Future<void> _rejoin() async {
    if (_localExitRequested ||
        _connecting ||
        _closing ||
        _revoked ||
        _sdkReconnecting ||
        _reconciling) {
      return;
    }

    setState(() {
      _connecting = true;
      _error = null;
    });

    try {
      _intentionalDisconnect = true;

      try {
        await _disconnectMeeting();
      } finally {
        _intentionalDisconnect = false;
      }

      if (!mounted || _closing || _revoked || !_repository.isCurrent) {
        return;
      }

      _mic = false;
      _camera = false;

      final latest = await _repository.get(_meeting.id);
      if (latest.id != _meeting.id || latest.projectId != _meeting.projectId) {
        throw const LiveMeetingException(
          'Meeting project mismatch.',
          status: 403,
        );
      }
      final capabilities = await _repository.capabilities(_meeting.id);

      if (!mounted || !_repository.isCurrent) return;

      setState(() => _meeting = latest);

      if (latest.isActive && !capabilities.canJoin) {
        _revokeAccess();
        return;
      }

      if (latest.isTerminal) {
        if (mounted && latest.status == LiveMeetingStatus.ended) {
          _openFinishedMeeting();
        }
        return;
      }

      if (!latest.isActive || !capabilities.canJoin) {
        throw const LiveMeetingException('The meeting is no longer available.');
      }

      final credentials = await _repository.join(
        latest.id,
        transcriptionConsent: null,
      );

      if (!mounted || !_repository.isCurrent) return;

      if (_revoked || _closing || _localExitRequested || !mounted) return;

      setState(() {
        _consent = credentials.transcriptionConsent;
      });

      await _connect(credentials);
    } catch (error) {
      if (_accessDenied(error)) {
        _revokeAccess();
        return;
      }
      if (mounted) {
        setState(() {
          _error = error is LiveMeetingException
              ? error.message
              : 'Unable to reconnect.';
        });
      }
    } finally {
      if (mounted) {
        setState(() => _connecting = false);
      }
    }
  }

  Future<void> _toggleMedia({required bool camera}) async {
    if (_mediaBusy || !_connected || !_repository.isCurrent || _closing) {
      return;
    }

    final participant = _room.localParticipant;

    if (participant == null) return;

    setState(() => _mediaBusy = true);

    final epoch = _mediaEpoch;
    final enabled = camera ? !_camera : !_mic;
    bool valid() =>
        mounted &&
        epoch == _mediaEpoch &&
        !_closing &&
        !_localExitRequested &&
        !_revoked &&
        _repository.isCurrent &&
        _connected &&
        !_sdkReconnecting &&
        identical(participant, _room.localParticipant);
    final device = camera ? 'Camera' : 'Microphone';
    try {
      Future<bool> change() async {
        final publication = camera
            ? await participant.setCameraEnabled(enabled)
            : await participant.setMicrophoneEnabled(enabled);
        if (enabled && !valid()) {
          final track = publication?.track;
          if (track != null) {
            await MeetingScreenShareController.stopLocalCapture(track);
          }
          return false;
        }
        return !enabled || (publication?.track != null && !publication!.muted);
      }

      final applied = enabled
          ? await PermissionRuntime.instance.requestCapturePermission(change)
          : await change();
      if (valid()) {
        _onRoomChanged();
        if (!applied) {
          _mediaError('$device did not start. Check device access and retry.');
        }
      }
    } catch (_) {
      if (valid()) {
        _onRoomChanged();
        _mediaError(
          enabled
              ? '$device could not start. Check permissions and whether the device is in use.'
              : '$device could not be turned off. Leave the meeting to disconnect.',
        );
      }
    } finally {
      if (mounted) setState(() => _mediaBusy = false);
    }
  }

  void _mediaError(String message) {
    if (!mounted || _revoked) return;

    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _switchCamera() async {
    if (!_connected ||
        !_camera ||
        _mediaBusy ||
        _closing ||
        !_repository.isCurrent) {
      return;
    }

    setState(() => _mediaBusy = true);

    try {
      final local = _room.localParticipant;

      if (local == null) return;

      for (final publication in local.videoTrackPublications) {
        final track = publication.track;

        if (publication.source == lk.TrackSource.camera &&
            track is lk.LocalVideoTrack) {
          final next = !_frontCamera;

          await track.setCameraPosition(
            next ? lk.CameraPosition.front : lk.CameraPosition.back,
          );

          if (mounted && _repository.isCurrent) {
            setState(() => _frontCamera = next);
          }

          break;
        }
      }
    } catch (_) {
      _mediaError('Camera switching is unavailable on this device.');
    } finally {
      if (mounted) setState(() => _mediaBusy = false);
    }
  }

  Future<void> _toggleScreenShare() async {
    if (!MeetingScreenShareController.supported ||
        !_connected ||
        _mediaBusy ||
        _closing ||
        !_repository.isCurrent) {
      return;
    }

    final local = _room.localParticipant;

    if (local == null) return;

    setState(() => _mediaBusy = true);

    try {
      if (_sharing) {
        await _screenShare.stop(local);
      } else {
        final started = await _screenShare.start(
          local,
          verifyAccess: () async {
            if (!mounted ||
                _closing ||
                _revoked ||
                !_connected ||
                !_repository.isCurrent) {
              return false;
            }
            final meetingId = _meeting.id;
            final projectId = _meeting.projectId;
            final latest = await _repository.get(meetingId);
            if (!mounted || _closing || _revoked || !_repository.isCurrent) {
              _checkAccess();
              return false;
            }
            if (!latest.isActive ||
                latest.projectId != projectId ||
                latest.id != meetingId) {
              _revokeAccess();
              return false;
            }
            final caps = await _repository.capabilities(meetingId);
            if (!caps.canJoin || !_repository.isCurrent) {
              _revokeAccess();
              return false;
            }
            return mounted &&
                !_closing &&
                !_revoked &&
                _connected &&
                _repository.isCurrent &&
                caps.canJoin &&
                _meeting.id == meetingId;
          },
          canContinue: () =>
              mounted &&
              !_closing &&
              !_revoked &&
              _connected &&
              _repository.isCurrent,
        );

        if (!started) {
          _mediaError('Screen sharing was not started.');
        }
      }

      if (mounted && _repository.isCurrent) {
        setState(() {
          _sharing = local.videoTrackPublications.any(
            (p) =>
                p.source == lk.TrackSource.screenShareVideo &&
                !p.muted &&
                p.track != null,
          );
        });
      }
    } catch (error) {
      if (_accessDenied(error)) {
        _revokeAccess();
        return;
      }
      _mediaError(
        'Sharing did not start. Check browser permissions and select a screen or tab.',
      );
    } finally {
      if (mounted) setState(() => _mediaBusy = false);
    }
  }

  Future<void> _updateConsent(bool value) async {
    if (_consentBusy || _closing || !_repository.isCurrent) {
      return;
    }

    setState(() => _consentBusy = true);

    try {
      final result = await _repository.updateConsent(_meeting.id, value);

      if (!mounted || !_repository.isCurrent) return;

      if (result['transcriptionConsent'] is! bool ||
          result['participantId'] != widget.credentials.participantId) {
        throw const FormatException('Invalid consent response.');
      }

      setState(() {
        _consent = result['transcriptionConsent'] as bool;
      });

      if (_consent != value) {
        _mediaError('The consent change was not confirmed.');
      }
    } catch (_) {
      _mediaError(
        'Consent could not be confirmed. '
        'Mute your microphone if you wish to stop speaking '
        'until the setting is verified.',
      );
    } finally {
      if (mounted) setState(() => _consentBusy = false);
    }
  }

  void _openInvitations() {
    if (!_repository.isCurrent ||
        _intelligence.capabilities?.canManageInvitations != true) {
      return;
    }

    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (_) => FractionallySizedBox(
        heightFactor: .86,
        child: ListenableBuilder(
          listenable: _intelligence,
          builder: (context, _) {
            if (!_repository.isCurrent ||
                _intelligence.capabilities?.canManageInvitations != true) {
              return const Center(child: Text('Invitation access restricted.'));
            }

            return MeetingInvitationsPanel(
              meetingId: _meeting.id,
              repository: _repository,
            );
          },
        ),
      ),
    );
  }

  void _openParticipants() {
    if (!_repository.isCurrent || _revoked || !_connected) {
      return;
    }

    showModalBottomSheet<void>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => FractionallySizedBox(
        heightFactor: .82,
        child: MeetingParticipantsPanel(
          meetingId: _meeting.id,
          room: _room,
          repository: _repository,
          intelligence: _intelligence,
        ),
      ),
    );
  }

  void _openFinishedMeeting() {
    if (!mounted) return;

    if (!_repository.isCurrent || _revoked) {
      Navigator.pop(context);
      return;
    }

    Navigator.of(context).pushReplacement(
      MaterialPageRoute<void>(
        builder: (_) => MeetingFinalizationScreen(meetingId: _meeting.id),
      ),
    );
  }

  void _openIntelligence() {
    if (!_repository.isCurrent ||
        (!_intelligence.canReadTranscript && !_intelligence.canUseCopilot)) {
      return;
    }

    if (MediaQuery.sizeOf(context).width >= 1000) {
      setState(() => _showIntelligence = !_showIntelligence);
      return;
    }

    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (sheetContext) => Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.viewInsetsOf(sheetContext).bottom,
        ),
        child: FractionallySizedBox(
          heightFactor: .86,
          child: MeetingIntelligencePanel(controller: _intelligence),
        ),
      ),
    );
  }

  Future<void> _leaveLocally() async {
    if (!mounted || _closing || _navigatingAway || !_lifecycle.beginClosing()) {
      return;
    }

    _intentionalDisconnect = true;

    setState(() {
      _localExitRequested = true;
      _closing = true;
      _connected = false;
      _sdkReconnecting = false;
      _showIntelligence = false;
      _exitMessage = null;
    });

    try {
      await _disconnectMeeting().timeout(const Duration(seconds: 12));

      if (!mounted) return;

      if (_connecting || _mediaBusy) {
        setState(() {
          _exitMessage =
              'A media operation is still finishing. '
              'Try leaving again shortly.';
        });
        return;
      }

      if (_repository.isCurrent && !_leaveNotificationStarted) {
        _leaveNotificationStarted = true;

        try {
          await _repository
              .leave(_meeting.id)
              .timeout(const Duration(seconds: 5));

          debugPrint('[MEETING-QA] Leave acknowledged');
        } catch (error) {
          debugPrint(
            '[MEETING-QA] Leave acknowledgement unavailable: '
            '${error.runtimeType}',
          );
        }
      }

      if (!mounted || _navigatingAway) return;

      if (ModalRoute.of(context)?.isCurrent != true) {
        setState(() {
          _exitMessage = 'Close the open panel, then select Leave again.';
        });
        return;
      }

      _navigatingAway = true;
      Navigator.of(context).pop();
    } on TimeoutException {
      if (mounted) {
        setState(() {
          _exitMessage =
              'Media cleanup is taking longer than expected. '
              'Select Leave again to check its progress.';
        });
      }

      debugPrint('[MEETING-QA] Local cleanup wait timed out');
    } catch (error) {
      if (mounted) {
        setState(() {
          _exitMessage =
              'Media cleanup could not be confirmed. '
              'Please try leaving again.';
        });
      }

      debugPrint('[MEETING-QA] Local leave failed: ${error.runtimeType}');
    } finally {
      _lifecycle.finishClosing();

      if (mounted && !_navigatingAway) {
        setState(() => _closing = false);
      }
    }
  }

  Future<void> _leave({bool end = false}) async {
    if (!end) {
      await _leaveLocally();
      return;
    }

    if (!mounted ||
        _localExitRequested ||
        _closing ||
        _navigatingAway ||
        _revoked ||
        !_repository.isCurrent ||
        !_meeting.isHost ||
        !PermissionRuntime.instance.cubit.allows(
          'Meetings.ManageLiveSessions',
        ) ||
        !_lifecycle.beginClosing()) {
      return;
    }

    setState(() => _closing = true);

    try {
      LiveMeetingRoom latest;

      try {
        latest = await _repository.end(_meeting.id);
      } catch (_) {
        latest = await _repository.get(_meeting.id);
      }

      if (!mounted || !_repository.isCurrent) return;

      if (latest.projectId != _meeting.projectId || !latest.isTerminal) {
        throw StateError('Meeting termination is unconfirmed.');
      }

      setState(() {
        _meeting = latest;
        _connected = false;
      });

      _intentionalDisconnect = true;

      try {
        await _disconnectMeeting().timeout(const Duration(seconds: 12));
      } catch (_) {
        if (mounted) {
          setState(() {
            _localExitRequested = true;
            _exitMessage =
                'The meeting has ended. Media cleanup is pending. '
                'Select Leave to continue.';
          });
        }
        return;
      }

      if (!mounted || _navigatingAway) return;

      if (ModalRoute.of(context)?.isCurrent != true) {
        setState(() {
          _localExitRequested = true;
          _exitMessage = 'The meeting has ended. Select Leave to continue.';
        });
        return;
      }

      _navigatingAway = true;

      if (latest.status == LiveMeetingStatus.ended) {
        _openFinishedMeeting();
      } else {
        Navigator.of(context).pop();
      }
    } catch (_) {
      if (mounted && !_revoked) {
        setState(() {
          _error =
              'Meeting end was not confirmed. '
              'Check its status before retrying.';
        });
      }
    } finally {
      _lifecycle.finishClosing();

      if (mounted && !_navigatingAway) {
        _lifecycle.updateConnection(
          _connected &&
              !_revoked &&
              _repository.isCurrent &&
              !_localExitRequested,
        );
        setState(() => _closing = false);
      }
    }
  }

  Future<void> _confirmEnd() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('End meeting for everyone?'),
        content: const Text('All participants will be disconnected.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Keep meeting'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('End meeting'),
          ),
        ],
      ),
    );

    if (mounted &&
        confirmed == true &&
        !_closing &&
        !_revoked &&
        _repository.isCurrent &&
        _meeting.isHost &&
        PermissionRuntime.instance.cubit.allows(
          'Meetings.ManageLiveSessions',
        )) {
      await _leave(end: true);
    }
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    WidgetsBinding.instance.removeObserver(this);
    CurrentUserService.instance.userNotifier.removeListener(_checkAccess);

    _statusTimer?.cancel();
    _permissionSubscription?.cancel();

    _repository.dispose();
    _intentionalDisconnect = true;
    _room.removeListener(_onRoomChanged);
    unawaited(_roomEvents.dispose());
    _intelligence.dispose();

    unawaited(
      _disposeRoom().catchError((Object error, StackTrace stack) {
        debugPrint('[MEETING-QA] Room disposal failed: ${error.runtimeType}');
      }),
    );

    super.dispose();
  }

  Future<void> _disposeRoom() async {
    try {
      await _stopCapture();
      await _screenShare.close();
    } catch (_) {
      debugPrint('Screen sharing cleanup unavailable.');
    }
    try {
      await _disconnectMeeting();
    } finally {
      await _room.dispose();
    }
  }

  @override
  Widget build(BuildContext context) {
    final participants = <lk.Participant>[
      if (_room.localParticipant case final local?) local,
      ..._room.remoteParticipants.values,
    ];

    return Scaffold(
      backgroundColor: Theme.of(context).colorScheme.surface,
      appBar: AppBar(
        toolbarHeight: MediaQuery.textScalerOf(
          context,
        ).scale(64).clamp(64.0, 112.0).toDouble(),
        titleSpacing: 0,
        title: Padding(
          padding: const EdgeInsets.only(right: 16),
          child: MeetingCallHeader(
            connectedDuration: _lifecycle.connectedDuration,
            title: _connectionPhase == MeetingConnectionPhase.restricted
                ? 'Live meeting'
                : _meeting.title,
            phase: _connectionPhase,
            startedAt: _meeting.startedAtUtc,
            endedAt: _meeting.endedAtUtc,
          ),
        ),
      ),
      body: SafeArea(
        child: Column(
          children: [
            if (_connectionPhase == MeetingConnectionPhase.connected)
              Material(
                color: Theme.of(context).colorScheme.surfaceContainer,
                child: SwitchListTile(
                  dense: true,
                  title: const Text('Transcription consent'),
                  value: _consent,
                  onChanged: _consentBusy || _revoked || !_connected
                      ? null
                      : _updateConsent,
                ),
              ),
            if (_error != null &&
                _connectionPhase == MeetingConnectionPhase.connected)
              Padding(
                padding: const EdgeInsets.all(12),
                child: Text(
                  _error!,
                  style: TextStyle(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                  textAlign: TextAlign.center,
                ),
              ),

            Expanded(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(
                    child: LayoutBuilder(
                      builder: (context, constraints) {
                        if (_localExitRequested) {
                          return Center(
                            child: SingleChildScrollView(
                              padding: const EdgeInsets.all(24),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  if (_closing)
                                    const CircularProgressIndicator()
                                  else
                                    Icon(
                                      Icons.info_outline_rounded,
                                      size: 36,
                                      color: Theme.of(
                                        context,
                                      ).colorScheme.onSurfaceVariant,
                                    ),
                                  const SizedBox(height: 20),
                                  Text(
                                    _closing
                                        ? 'Leaving meeting'
                                        : 'Finish leaving',
                                    style: Theme.of(
                                      context,
                                    ).textTheme.titleLarge,
                                    textAlign: TextAlign.center,
                                  ),
                                  const SizedBox(height: 12),
                                  Text(
                                    _exitMessage ??
                                        'Closing your meeting connection.',
                                    textAlign: TextAlign.center,
                                  ),
                                ],
                              ),
                            ),
                          );
                        }

                        if (_connectionPhase !=
                                MeetingConnectionPhase.connected ||
                            participants.isEmpty) {
                          return MeetingConnectionView(
                            phase: _connectionPhase,
                            onReturnToLobby: _revoked && !_closing
                                ? _leaveLocally
                                : null,
                            onReconnect:
                                _reconciling || _closing || _sdkReconnecting
                                ? null
                                : _rejoin,
                          );
                        }

                        return MeetingParticipantGrid(
                          itemCount: participants.length,
                          focusedIndex: participants.indexWhere(
                            LiveParticipantTile.hasScreenShare,
                          ),
                          itemBuilder: (context, index) => LiveParticipantTile(
                            key: ValueKey(participants[index].identity),
                            participant: participants[index],
                          ),
                        );
                      },
                    ),
                  ),
                  if (_showIntelligence &&
                      _connectionPhase == MeetingConnectionPhase.connected &&
                      !_revoked &&
                      MediaQuery.sizeOf(context).width >= 1000)
                    SizedBox(
                      width: 360,
                      child: Material(
                        child: MeetingIntelligencePanel(
                          controller: _intelligence,
                        ),
                      ),
                    ),
                ],
              ),
            ),
            ListenableBuilder(
              listenable: _intelligence,
              builder: (context, _) {
                final connected =
                    _connectionPhase == MeetingConnectionPhase.connected;

                bool canAct() =>
                    mounted &&
                    !_closing &&
                    !_revoked &&
                    _repository.isCurrent &&
                    _connected &&
                    !_sdkReconnecting;

                VoidCallback guarded(VoidCallback action) {
                  return () {
                    if (canAct()) action();
                  };
                }

                final mediaAvailable = connected && !_mediaBusy && !_closing;

                final canInvite =
                    _intelligence.capabilities?.canManageInvitations == true;

                final canUseJarvis =
                    _intelligence.canUseCopilot ||
                    _intelligence.canReadTranscript;

                final canEnd =
                    _meeting.isHost &&
                    _intelligence.capabilities?.isHost == true &&
                    PermissionRuntime.instance.cubit.allows(
                      'Meetings.ManageLiveSessions',
                    );

                return MeetingControlsBar(
                  connected: connected,
                  closing: _closing,
                  onLeave: _closing ? null : () => _leave(),
                  primaryActions: [
                    MeetingControlAction(
                      icon: _mic ? Icons.mic : Icons.mic_off,
                      label: 'Mic',
                      active: _mic,
                      onPressed: mediaAvailable
                          ? guarded(() {
                              if (!_mediaBusy) {
                                _toggleMedia(camera: false);
                              }
                            })
                          : null,
                    ),
                    MeetingControlAction(
                      icon: _camera ? Icons.videocam : Icons.videocam_off,
                      label: 'Camera',
                      active: _camera,
                      onPressed: mediaAvailable
                          ? guarded(() {
                              if (!_mediaBusy) {
                                _toggleMedia(camera: true);
                              }
                            })
                          : null,
                    ),
                    if (MeetingScreenShareController.supported)
                      MeetingControlAction(
                        icon: _sharing
                            ? Icons.stop_screen_share_outlined
                            : Icons.screen_share_outlined,
                        label: _sharing ? 'Stop share' : 'Share',
                        active: _sharing,
                        onPressed: mediaAvailable
                            ? guarded(() {
                                if (!_mediaBusy) {
                                  _toggleScreenShare();
                                }
                              })
                            : null,
                      ),
                  ],
                  secondaryActions: [
                    MeetingControlAction(
                      icon: Icons.people_outline,
                      label: 'Participants',
                      onPressed: connected
                          ? guarded(() => _openParticipants())
                          : null,
                    ),
                    if (!kIsWeb &&
                        (defaultTargetPlatform == TargetPlatform.android ||
                            defaultTargetPlatform == TargetPlatform.iOS))
                      MeetingControlAction(
                        icon: Icons.cameraswitch_outlined,
                        label: 'Switch camera',
                        onPressed: mediaAvailable && _camera
                            ? guarded(() {
                                if (!_mediaBusy && _camera) {
                                  _switchCamera();
                                }
                              })
                            : null,
                      ),
                    if (canInvite)
                      MeetingControlAction(
                        icon: Icons.person_add_alt_1,
                        label: 'Guest invitations',
                        onPressed: guarded(() {
                          if (_intelligence
                                  .capabilities
                                  ?.canManageInvitations ==
                              true) {
                            _openInvitations();
                          }
                        }),
                      ),
                  ],
                  onJarvis: connected && canUseJarvis
                      ? guarded(() {
                          if (_intelligence.canUseCopilot ||
                              _intelligence.canReadTranscript) {
                            _openIntelligence();
                          }
                        })
                      : null,
                  onEnd: connected && canEnd
                      ? guarded(() {
                          if (_meeting.isHost &&
                              _intelligence.capabilities?.isHost == true &&
                              PermissionRuntime.instance.cubit.allows(
                                'Meetings.ManageLiveSessions',
                              )) {
                            _confirmEnd();
                          }
                        })
                      : null,
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}
