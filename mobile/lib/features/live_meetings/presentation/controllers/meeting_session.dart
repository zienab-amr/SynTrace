part of '../screens/live_meeting_call_screen.dart';

/// One connection per authenticated call. Routes only observe this object.
/// No build context, route or widget owns a media resource.
class MeetingSession extends ChangeNotifier with WidgetsBindingObserver {
  MeetingSession({
    required LiveMeetingRoom meeting,
    required LiveMeetingCredentials credentials,
    required this.initialCamera,
    required this.initialMicrophone,
    lk.Room? room,
    MeetingAccessController? access,
    LiveMeetingRepository? repository,
    MeetingIntelligenceController? intelligence,
  }) : _room = room ?? lk.Room(),
       _access = access ?? MeetingAccessController(),
       _repository = repository ?? LiveMeetingRepository(),
       _intelligence =
           intelligence ?? MeetingIntelligenceController(meetingId: meeting.id),
       _meeting = meeting,
       _participantId = credentials.participantId,
       _consent = credentials.transcriptionConsent {
    WidgetsBinding.instance.addObserver(this);
    unawaited(_intelligence.initialize());

    _room.addListener(_onRoomChanged);
    _bindRoomEvents();

    CurrentUserService.instance.userNotifier.addListener(_checkAccess);

    _permissionSubscription = PermissionRuntime.instance.cubit.stream.listen(
      (_) => _checkAccess(),
    );

    _statusTimer = Timer.periodic(const Duration(seconds: 15), (_) {
      if (!_connecting && !_closing && !_revoked) {
        unawaited(_reconcileMeeting());
      }
    });

    unawaited(_connect(credentials));
  }

  final lk.Room _room;
  final bool initialCamera;
  final bool initialMicrophone;
  String _participantId;
  final _completion = Completer<bool>();
  Future<bool> get completed => _completion.future;
  bool get _alive => !_lifecycle.isDisposed && !_completion.isCompleted;

  void _change(VoidCallback change) {
    if (!_alive) return;
    change();
    notifyListeners();
  }

  void _finish({bool showAnalysis = false}) {
    if (!_alive) return;
    _navigatingAway = true;
    _statusTimer?.cancel();
    _completion.complete(showAnalysis && !_revoked && _repository.isCurrent);
  }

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

  // Reuse successful teardown through leave, revocation and final disposal.
  // A new connection (including a late completion) starts a new lifetime.
  bool _disconnected = false;
  bool _captureStoppedForDisconnect = false;
  static const _disconnectTimeout = Duration(seconds: 12);
  Future<void> _disconnectMeeting() {
    if (_disconnected) return Future<void>.value();
    return _lifecycle.disconnect(
      disconnectRoom: () async {
        try {
          await _stopCapture();
          _captureStoppedForDisconnect = true;
        } finally {
          await _room.disconnect();
          _disconnected = true;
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
  // Status work belongs to the repository generation that started it.
  // A cancelled request (or an in-flight Copilot read) must never prevent
  // an authorized replacement repository from reconnecting the room.
  LiveMeetingRepository? _reconcilingRepository;
  bool get _reconciling => identical(_reconcilingRepository, _repository);
  bool _sdkReconnecting = false;
  bool _intentionalDisconnect = false;
  bool _navigatingAway = false;
  bool _localExitRequested = false;
  Future<bool>? _leaveNotification;
  String? _exitMessage;

  LiveMeetingRepository _repository;
  final MeetingAccessController _access;
  bool _recovering = false;

  LiveMeetingRoom _meeting;
  final MeetingIntelligenceController _intelligence;

  bool _showIntelligence = false;
  bool _frontCamera = true;
  bool _sharing = false;
  bool _consentBusy = false;
  bool _consent;

  StreamSubscription<dynamic>? _permissionSubscription;

  bool _connecting = true;
  bool _connected = false;
  bool _closing = false;
  bool _mediaBusy = false;
  bool _revoked = false;
  bool _mic = false;
  bool _camera = false;

  String? _error;
  static const _statusWarning =
      'Unable to verify meeting status. Check your connection and retry.';

  MeetingConnectionPhase get _connectionPhase {
    if (_localExitRequested) {
      return MeetingConnectionPhase.disconnected;
    }
    if (_recovering && !_revoked) return MeetingConnectionPhase.reconnecting;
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
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!_alive || _closing || _revoked || _localExitRequested) return;

    if (state == AppLifecycleState.resumed) {
      _checkAccess();

      if (!_revoked && !_connecting) {
        unawaited(_reconcileMeeting());
      }
    }
  }

  void _checkAccess() {
    if (!_alive || _revoked || _repository.isCurrent) return;
    if (!_access.sameSession || _closing || _localExitRequested) {
      _revokeAccess();
    } else if (!_recovering) {
      unawaited(_recoverAccess());
    }
  }

  // A refreshed permission snapshot invalidates the old resource guard even
  // when role names stay the same. Stop all media before checking membership.
  Future<void> _recoverAccess() async {
    final wasConnected = _connected || _sdkReconnecting;
    _intentionalDisconnect = true;
    _change(() {
      _recovering = true;
      _connected = _sdkReconnecting = _mic = _camera = _sharing = false;
      _showIntelligence = false;
    });
    _lifecycle.updateConnection(false);
    _repository.dispose();
    const bound = Duration(seconds: 10);
    final stopped = _disconnectMeeting()
        .timeout(bound)
        .then((_) => true, onError: (Object _) => false);
    LiveMeetingRepository? candidate;
    LiveMeetingRepository? intelligence;
    bool active() => _alive && !_closing && !_localExitRequested && !_revoked;
    try {
      if (!await stopped || !active() || !_access.sameSession || _connecting) {
        if (active()) _revokeAccess();
        return;
      }
      final next = candidate = await _access.recover().timeout(bound);
      if (!active()) return;
      if (next == null || !next.isCurrent || !_access.canReadMeetings) {
        _revokeAccess();
        return;
      }
      final latest = await next.get(_meeting.id).timeout(bound);
      if (!active()) return;
      if (!next.isCurrent ||
          !_access.canReadMeetings ||
          latest.id != _meeting.id ||
          latest.projectId != _meeting.projectId ||
          latest.isHost != _meeting.isHost) {
        _revokeAccess();
        return;
      }
      if (latest.isTerminal) {
        _repository = next;
        candidate = null;
        _finish(showAnalysis: latest.status == LiveMeetingStatus.ended);
        return;
      }
      final caps = await next.capabilities(latest.id).timeout(bound);
      if (!active()) return;
      if (!next.isCurrent ||
          !_access.canReadMeetings ||
          !latest.isActive ||
          !caps.canJoin ||
          caps.isHost != latest.isHost) {
        _revokeAccess();
        return;
      }
      // Independent guards prevent a disposed Copilot panel from cancelling
      // the call's own requests. Never reuse a previous generation's data.
      final ai = intelligence = await _access.recover().timeout(bound);
      if (!active()) return;
      if (ai == null ||
          !ai.isCurrent ||
          !next.isCurrent ||
          !_access.canReadMeetings) {
        _revokeAccess();
        return;
      }
      _repository = next;
      candidate = null;
      _intelligence.replaceRepository(ai);
      intelligence = null;
      _meeting = latest;
      _error = null;
    } catch (_) {
      if (active()) _revokeAccess();
      return;
    } finally {
      candidate?.dispose();
      intelligence?.dispose();
      if (active()) {
        _intentionalDisconnect = false;
        _change(() => _recovering = false);
      }
    }
    // Rejoin uses a new server token. Do not restart publishing devices.
    if (active() && wasConnected && !_mediaBusy && !_reconciling) {
      await _rejoin();
    }
  }

  bool _accessDenied(Object failure) {
    if (!_repository.isCurrent) {
      _checkAccess();
      return false;
    }
    return failure is LiveMeetingException &&
        const [401, 403, 404].contains(failure.status);
  }

  void _revokeAccess() {
    if (!_alive || _revoked) return;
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

    _connected = false;
    _finish();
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
      if (!_alive || _closing || _revoked || _recovering || _localExitRequested) {
        return;
      }

      _change(() {
        _connected = false;
        _sdkReconnecting = true;
        _lifecycle.updateConnection(false);
        _error = 'Connection interrupted. Reconnecting...';
      });
    });

    _roomEvents.on<lk.RoomReconnectedEvent>((event) {
      if (!_alive || _closing || _revoked || _recovering || _localExitRequested) {
        return;
      }

      if (!_repository.isCurrent) {
        _checkAccess();
        return;
      }
      _change(() {
        _sdkReconnecting = false;
        _connected = true;
        _lifecycle.updateConnection(true);
        _error = null;
      });

      unawaited(_reconcileMeeting());
    });

    _roomEvents.on<lk.RoomDisconnectedEvent>((event) {
      if (!_alive ||
          _closing ||
          _revoked ||
          _intentionalDisconnect ||
          _localExitRequested) {
        return;
      }
      unawaited(
        _stopCapture().catchError((Object error, StackTrace stack) {
          debugPrint(
            '[MEETING-QA] Capture cleanup failed: ${error.runtimeType}',
          );
        }),
      );

      _change(() {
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
        _connecting ||
        _reconciling ||
        _closing ||
        _revoked ||
        !_repository.isCurrent ||
        !_alive) {
      return;
    }

    final repository = _repository;
    _reconcilingRepository = repository;

    try {
      final latest = await repository.get(_meeting.id);
      if (!identical(repository, _repository)) return;
      _checkAccess();
      if (!_alive || !_repository.isCurrent || _closing || _revoked) {
        return;
      }

      if (latest.id != _meeting.id || latest.projectId != _meeting.projectId) {
        throw const LiveMeetingException('Meeting scope changed.', status: 403);
      }

      _change(() {
        _meeting = latest;
        if (_error == _statusWarning) _error = null;
      });

      if (latest.isTerminal) {
        // The server has confirmed the terminal state. Use the same bounded
        // local retirement path as explicit Leave/End, even if the SDK hangs.
        await _leaveLocally();
        return;
      }

      final caps = await repository.capabilities(_meeting.id);
      if (!identical(repository, _repository)) return;

      if (!_alive || !_repository.isCurrent || _closing) {
        return;
      }

      if (latest.isActive && !caps.canJoin) {
        _revokeAccess();
        return;
      }

      if (!_alive || _closing || _revoked || !_repository.isCurrent) {
        return;
      }

      await _intelligence.refresh();
      if (!identical(repository, _repository)) return;

      if (_alive &&
          !_closing &&
          !_revoked &&
          _repository.isCurrent &&
          !_connected &&
          !_sdkReconnecting) {
        _change(() {
          _error = 'Connection lost. Rejoin when ready.';
        });
      }
    } catch (failure) {
      if (!identical(repository, _repository) || _recovering) return;
      if (_accessDenied(failure)) {
        _revokeAccess();
        return;
      }
      if (_alive && !_revoked && !_closing) {
        _change(() {
          _error = _statusWarning;
        });
      }
    } finally {
      if (identical(_reconcilingRepository, repository)) {
        _reconcilingRepository = null;
        if (_alive && !_connected) notifyListeners();
      }
    }
  }

  void _onRoomChanged() {
    if (_localExitRequested ||
        !_alive ||
        _revoked ||
        _closing ||
        _navigatingAway ||
        !_repository.isCurrent) {
      return;
    }

    _change(() {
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
      if (_alive) _change(() => _connecting = false);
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

      _captureStoppedForDisconnect = false;
      _disconnected = false;
      await _room.connect(
        credentials.serverUrl,
        credentials.participantToken,
        connectOptions: const lk.ConnectOptions(autoSubscribe: true),
      );
      _disconnected = false;

      if (!_alive ||
          !_repository.isCurrent ||
          _revoked ||
          _closing ||
          _localExitRequested) {
        await _disconnectMeeting();
        return;
      }

      _lifecycle.updateConnection(true);
      _change(() {
        _connected = true;
        _error = null;
      });
      if (!_initialMediaApplied) {
        _initialMediaApplied = true;
        if (initialMicrophone && _alive && _repository.isCurrent) {
          await _toggleMedia(camera: false);
        }
        if (initialCamera && _alive && _repository.isCurrent) {
          await _toggleMedia(camera: true);
        }
      }
    } catch (_) {
      if (_alive) {
        _change(() {
          _error = 'Unable to connect to the meeting.';
        });
      }
    } finally {
      if (_alive) {
        _change(() => _connecting = false);
      }
    }
  }

  Future<void> _rejoin() async {
    if (_localExitRequested ||
        _connected ||
        _recovering ||
        _mediaBusy ||
        _lifecycle.hasPendingDisconnect ||
        _connecting ||
        _closing ||
        _revoked ||
        _sdkReconnecting ||
        _reconciling) {
      return;
    }

    _change(() {
      _connecting = true;
      _error = null;
    });

    try {
      _intentionalDisconnect = true;

      try {
        await _disconnectMeeting().timeout(_disconnectTimeout);
      } finally {
        _intentionalDisconnect = false;
      }

      if (!_alive || _closing || _revoked || !_repository.isCurrent) {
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

      if (!_alive || !_repository.isCurrent) return;

      _change(() => _meeting = latest);

      if (latest.isActive && !capabilities.canJoin) {
        _revokeAccess();
        return;
      }

      if (latest.isTerminal) {
        _finish(showAnalysis: latest.status == LiveMeetingStatus.ended);
        return;
      }

      if (!latest.isActive || !capabilities.canJoin) {
        throw const LiveMeetingException('The meeting is no longer available.');
      }

      final credentials = await _repository.join(
        latest.id,
        transcriptionConsent: null,
      );

      if (!_alive || !_repository.isCurrent) return;

      if (_revoked || _closing || _localExitRequested || !_alive) return;

      _change(() {
        _participantId = credentials.participantId;
        _consent = credentials.transcriptionConsent;
      });

      await _connect(credentials);
    } catch (error) {
      if (_accessDenied(error)) {
        _revokeAccess();
        return;
      }
      if (_alive) {
        _change(() {
          _error = error is TimeoutException
              ? 'Previous connection is still closing. Leave and join again.'
              : error is LiveMeetingException
              ? error.message
              : 'Unable to reconnect.';
        });
      }
    } finally {
      if (_alive) {
        _change(() => _connecting = false);
      }
    }
  }

  Future<void> _toggleMedia({required bool camera}) async {
    if (_mediaBusy || !_connected || !_repository.isCurrent || _closing) {
      return;
    }

    final participant = _room.localParticipant;

    if (participant == null) return;

    _change(() => _mediaBusy = true);

    final epoch = _mediaEpoch;
    final enabled = camera ? !_camera : !_mic;
    bool valid() =>
        _alive &&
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
      if (_alive) _change(() => _mediaBusy = false);
    }
  }

  void _mediaError(String message) {
    if (!_revoked) _change(() => _error = message);
  }

  Future<void> _switchCamera() async {
    if (!_connected ||
        !_camera ||
        _mediaBusy ||
        _closing ||
        !_repository.isCurrent) {
      return;
    }

    _change(() => _mediaBusy = true);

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

          if (_alive && _repository.isCurrent) {
            _change(() => _frontCamera = next);
          }

          break;
        }
      }
    } catch (_) {
      _mediaError('Camera switching is unavailable on this device.');
    } finally {
      if (_alive) _change(() => _mediaBusy = false);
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

    _change(() => _mediaBusy = true);

    try {
      if (_sharing) {
        await _screenShare.stop(local);
      } else {
        final started = await _screenShare.start(
          local,
          verifyAccess: () async {
            if (!_alive ||
                _closing ||
                _revoked ||
                !_connected ||
                !_repository.isCurrent) {
              return false;
            }
            final meetingId = _meeting.id;
            final projectId = _meeting.projectId;
            final latest = await _repository.get(meetingId);
            if (!_alive || _closing || _revoked || !_repository.isCurrent) {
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
            if (!_repository.isCurrent) {
              _checkAccess();
              return false;
            }
            if (!caps.canJoin) {
              _revokeAccess();
              return false;
            }
            return _alive &&
                !_closing &&
                !_revoked &&
                _connected &&
                _repository.isCurrent &&
                caps.canJoin &&
                _meeting.id == meetingId;
          },
          canContinue: () =>
              _alive &&
              !_closing &&
              !_revoked &&
              _connected &&
              _repository.isCurrent,
        );

        if (!started) {
          _mediaError('Screen sharing was not started.');
        }
      }

      if (_alive && _repository.isCurrent) {
        _change(() {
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
      if (_alive) _change(() => _mediaBusy = false);
    }
  }

  Future<void> _updateConsent(bool value) async {
    if (_consentBusy || _closing || !_repository.isCurrent) {
      return;
    }

    _change(() => _consentBusy = true);

    try {
      final result = await _repository.updateConsent(_meeting.id, value);

      if (!_alive || !_repository.isCurrent) return;

      if (result['transcriptionConsent'] is! bool ||
          result['participantId'] != _participantId) {
        throw const FormatException('Invalid consent response.');
      }

      _change(() {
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
      if (_alive) _change(() => _consentBusy = false);
    }
  }

  /// Never reuse a room whose teardown is still pending. An explicit server
  /// leave (or a verified terminal meeting) can retire that room when local
  /// capture has already stopped. Keep the session reserved until then.
  Future<void> _completeLocalExit() async {
    var transportClosed = false;
    try {
      await _disconnectMeeting().timeout(_disconnectTimeout);
      transportClosed = true;
    } catch (error) {
      debugPrint(
        '[MEETING-QA] Local cleanup unavailable: ${error.runtimeType}',
      );
    }

    if (!_alive) return;
    if ((!transportClosed && !_captureStoppedForDisconnect) ||
        _connecting ||
        _mediaBusy) {
      _change(() {
        _exitMessage =
            'Media cleanup is still pending. Try Leave again shortly.';
      });
      return;
    }

    // A 204 means the backend has removed this participant's media identity.
    // Share an in-flight request across explicit Leave retries to avoid
    // issuing another potentially destructive request after a lost response.
    var remoteClosed = _meeting.isTerminal;
    if (_repository.isCurrent && !remoteClosed) {
      final request = _leaveNotification ??= _notifyLeave();
      try {
        remoteClosed = await request.timeout(const Duration(seconds: 5));
        if (!remoteClosed &&
            !transportClosed &&
            identical(_leaveNotification, request)) {
          _leaveNotification = null;
        }
      } on TimeoutException {
        // Keep waiting on this request if the user retries before it settles.
        debugPrint('[MEETING-QA] Leave acknowledgement timed out');
      }
    }

    if (!_alive || _navigatingAway) return;
    if (!transportClosed && !remoteClosed) {
      _change(() {
        _exitMessage =
            'Unable to confirm disconnection. Check your connection and select Leave again.';
      });
      return;
    }
    _finish(showAnalysis: _meeting.status == LiveMeetingStatus.ended);
  }

  Future<bool> _notifyLeave() async {
    try {
      await _repository.leave(_meeting.id);
      debugPrint('[MEETING-QA] Leave acknowledged');
      return true;
    } catch (error) {
      debugPrint(
        '[MEETING-QA] Leave acknowledgement unavailable: ${error.runtimeType}',
      );
      return false;
    }
  }

  void _beginLocalExit() {
    _intentionalDisconnect = true;
    _change(() {
      _localExitRequested = true;
      _closing = true;
      _connected = false;
      _mic = _camera = _sharing = false;
      _sdkReconnecting = false;
      _showIntelligence = false;
      _exitMessage = null;
    });
  }

  Future<void> _leaveLocally() async {
    if (!_alive || _closing || _navigatingAway || !_lifecycle.beginClosing()) {
      return;
    }

    _beginLocalExit();
    try {
      await _completeLocalExit();
    } finally {
      _lifecycle.finishClosing();
      if (_alive && !_navigatingAway) {
        _change(() => _closing = false);
      }
    }
  }

  Future<void> _leave({bool end = false}) async {
    if (!end) {
      await _leaveLocally();
      return;
    }

    if (!_alive ||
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

    _change(() => _closing = true);

    try {
      LiveMeetingRoom latest;

      try {
        latest = await _repository.end(_meeting.id);
      } catch (_) {
        latest = await _repository.get(_meeting.id);
      }

      if (!_alive || !_repository.isCurrent) return;

      if (latest.id != _meeting.id ||
          latest.projectId != _meeting.projectId ||
          !latest.isTerminal) {
        throw StateError('Meeting termination is unconfirmed.');
      }

      _change(() => _meeting = latest);
      _beginLocalExit();
      await _completeLocalExit();
    } catch (_) {
      if (_alive && !_revoked) {
        _change(() {
          _error =
              'Meeting end was not confirmed. '
              'Check its status before retrying.';
        });
      }
    } finally {
      _lifecycle.finishClosing();

      if (_alive && !_navigatingAway) {
        _lifecycle.updateConnection(
          _connected &&
              !_revoked &&
              _repository.isCurrent &&
              !_localExitRequested,
        );
        _change(() => _closing = false);
      }
    }
  }

  @override
  void dispose() {
    _finish();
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
      await _stopCapture().timeout(_disconnectTimeout);
      await _screenShare.close().timeout(_disconnectTimeout);
    } catch (_) {
      debugPrint('Screen sharing cleanup unavailable.');
    }
    try {
      await _disconnectMeeting().timeout(_disconnectTimeout);
    } on TimeoutException {
      debugPrint('[MEETING-QA] Retired room disconnect timed out');
    } finally {
      // This room belongs only to the retired session. LiveKit disposal
      // marks the old engine closed, and no new session can reuse it.
      await _room.dispose();
    }
  }
}
