import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:syntrace/core/permissions/permission_runtime.dart';
import 'package:flutter_background/flutter_background.dart';
import 'package:livekit_client/livekit_client.dart' as lk;

class MeetingScreenShareController {
  MeetingScreenShareController()
    : _capture = _startCapture,
      _stopTrack = stopLocalCapture,
      _isAndroidOverride = null,
      _requestCapturePermission = _defaultRequestCapturePermission,
      _initializeBackground = _defaultInitializeBackground,
      _isBackgroundEnabled = _defaultIsBackgroundEnabled,
      _enableBackground = _defaultEnableBackground,
      _disableBackground = _defaultDisableBackground;

  @visibleForTesting
  MeetingScreenShareController.withCapture(this._capture)
    : _stopTrack = stopLocalCapture,
      _isAndroidOverride = null,
      _requestCapturePermission = _defaultRequestCapturePermission,
      _initializeBackground = _defaultInitializeBackground,
      _isBackgroundEnabled = _defaultIsBackgroundEnabled,
      _enableBackground = _defaultEnableBackground,
      _disableBackground = _defaultDisableBackground;

  @visibleForTesting
  MeetingScreenShareController.forTesting({
    required Future<lk.LocalVideoTrack> Function() capture,
    Future<void> Function(lk.LocalTrack track)? stopTrack,
    bool isAndroid = false,
    Future<bool> Function()? requestCapturePermission,
    Future<bool> Function()? initializeBackground,
    bool Function()? isBackgroundEnabled,
    Future<bool> Function()? enableBackground,
    Future<void> Function()? disableBackground,
  }) : _capture = capture,
       _stopTrack = stopTrack ?? stopLocalCapture,
       _isAndroidOverride = isAndroid,
       _requestCapturePermission =
           requestCapturePermission ?? (() async => true),
       _initializeBackground = initializeBackground ?? (() async => true),
       _isBackgroundEnabled = isBackgroundEnabled ?? (() => false),
       _enableBackground = enableBackground ?? (() async => true),
       _disableBackground = disableBackground ?? (() async {});

  static Future<lk.LocalVideoTrack> _startCapture() {
    if (!supported) throw UnsupportedError('Screen capture unavailable');
    return lk.LocalVideoTrack.createScreenShareTrack();
  }

  static Future<bool> _defaultRequestCapturePermission() =>
      // ignore: experimental_member_use
      lk.Hardware.instance.requestCapturePermission();

  static Future<bool> _defaultInitializeBackground() =>
      FlutterBackground.initialize(
        androidConfig: const FlutterBackgroundAndroidConfig(
          notificationTitle: 'SynTrace screen sharing',
          notificationText: 'Your screen is being shared in a meeting.',
          shouldRequestBatteryOptimizationsOff: false,
          enableWifiLock: false,
          showBadge: false,
        ),
      );

  static bool _defaultIsBackgroundEnabled() =>
      FlutterBackground.isBackgroundExecutionEnabled;

  static Future<bool> _defaultEnableBackground() =>
      FlutterBackground.enableBackgroundExecution();

  static Future<void> _defaultDisableBackground() =>
      FlutterBackground.disableBackgroundExecution();

  final Future<lk.LocalVideoTrack> Function() _capture;
  final Future<void> Function(lk.LocalTrack track) _stopTrack;
  final bool? _isAndroidOverride;
  final Future<bool> Function() _requestCapturePermission;
  final Future<bool> Function() _initializeBackground;
  final bool Function() _isBackgroundEnabled;
  final Future<bool> Function() _enableBackground;
  final Future<void> Function() _disableBackground;

  bool _ownsService = false;
  int? _serviceOwnerEpoch;
  bool _closed = false;
  Future<void>? _stopInFlight;
  int _epoch = 0;
  lk.LocalVideoTrack? _display;
  int? _displayOwnerEpoch;

  lk.LocalVideoTrack? get display => _display;

  @visibleForTesting
  bool get ownsService => _ownsService;

  @visibleForTesting
  int get epoch => _epoch;

  // An unpublished display track is invisible to Room.disconnect(). Keep
  // ownership across capture, permission verification and publication.
  Future<void> cancelCapture() async {
    _epoch++;
    final display = _display;
    _display = null;
    _displayOwnerEpoch = null;
    if (display != null) await _stopTrack(display);
  }

  static Future<void> stopLocalCapture(lk.LocalTrack track) async {
    try {
      await track.mediaStreamTrack.stop();
    } catch (_) {
      // A browser may already have ended the underlying track.
    }
    try {
      await track.stop();
    } catch (_) {
      // Continue cleanup of the other devices and the room.
    }
  }

  static bool get supported =>
      kIsWeb || defaultTargetPlatform == TargetPlatform.android;

  bool get _isAndroid =>
      _isAndroidOverride ??
      (!kIsWeb && defaultTargetPlatform == TargetPlatform.android);

  Future<void> _releaseOwnedDisplay(
    int attempt,
    lk.LocalVideoTrack? track,
  ) async {
    if (_displayOwnerEpoch == attempt) {
      _display = null;
      _displayOwnerEpoch = null;
    }
    if (track != null) {
      await _stopTrack(track);
    }
  }

  Future<void> _releaseOwnedService(int attempt) async {
    if (!_isAndroid || !_ownsService || _serviceOwnerEpoch != attempt) return;
    await _disableBackground();
    final stillEnabled = _isBackgroundEnabled();
    if (!stillEnabled && _serviceOwnerEpoch == attempt) {
      _ownsService = false;
      _serviceOwnerEpoch = null;
    } else if (_serviceOwnerEpoch == attempt) {
      _ownsService = stillEnabled;
    }
  }

  Future<void> _stopOwned(
    int attempt,
    lk.LocalParticipant participant,
    lk.LocalVideoTrack? track,
  ) async {
    try {
      await _releaseOwnedDisplay(attempt, track);
      if (attempt == _epoch) {
        await participant.setScreenShareEnabled(false);
      }
    } finally {
      await _releaseOwnedService(attempt);
    }
  }

  Future<bool> start(
    lk.LocalParticipant participant, {
    required bool Function() canContinue,
    required Future<bool> Function() verifyAccess,
  }) async {
    if (_closed || _stopInFlight != null || !canContinue()) {
      return false;
    }

    final attempt = ++_epoch;
    bool valid() => !_closed && attempt == _epoch && canContinue();
    lk.LocalVideoTrack? attemptTrack;
    bool attemptEnabledService = false;

    try {
      if (_isAndroid) {
        // Required by LiveKit Android media projection integration.
        final granted = await PermissionRuntime.instance
            .requestCapturePermission(_requestCapturePermission);

        if (!granted || !valid()) {
          return false;
        }

        final initialized = await _initializeBackground();

        if (!initialized || !valid()) {
          return false;
        }

        if (_isBackgroundEnabled()) {
          throw StateError('Another background service is active.');
        }

        final enabled = await _enableBackground();
        if (!enabled) {
          return false;
        }

        attemptEnabledService = true;
        if (!valid()) {
          // Do not claim or touch _ownsService/_serviceOwnerEpoch belonging
          // to a newer attempt; disable only if no newer attempt owns one.
          if (!_ownsService) {
            await _disableBackground();
          }
          return false;
        }
        _ownsService = true;
        _serviceOwnerEpoch = attempt;
      }

      if (!valid()) {
        await _releaseOwnedService(attempt);
        return false;
      }

      // getDisplayMedia needs a user gesture. Acquire locally in the click
      // handler, then recheck the exact meeting before publishing any pixels.
      await PermissionRuntime.instance.requestCapturePermission(() async {
        attemptTrack = await _capture();
        return true;
      });
      if (!valid()) {
        await _releaseOwnedDisplay(attempt, attemptTrack);
        await _releaseOwnedService(attempt);
        return false;
      }
      _display = attemptTrack;
      _displayOwnerEpoch = attempt;

      if (!await verifyAccess() || !valid()) {
        await _releaseOwnedDisplay(attempt, attemptTrack);
        await _releaseOwnedService(attempt);
        return false;
      }
      await participant.publishVideoTrack(attemptTrack!);

      final published = participant.videoTrackPublications.any(
        (publication) =>
            publication.source == lk.TrackSource.screenShareVideo &&
            !publication.muted &&
            identical(publication.track, attemptTrack),
      );

      if (!published || !valid()) {
        await _stopOwned(attempt, participant, attemptTrack);
        return false;
      }

      return true;
    } catch (_) {
      try {
        if (attemptEnabledService &&
            _serviceOwnerEpoch != attempt &&
            !_ownsService) {
          await _disableBackground();
        }
        await _stopOwned(attempt, participant, attemptTrack);
      } catch (_) {
        // The room lifecycle owns final track cleanup.
      }

      rethrow;
    }
  }

  Future<void> stop(lk.LocalParticipant participant) {
    final pending = _stopInFlight;
    if (pending != null) return pending;
    final completion = Completer<void>();
    _stopInFlight = completion.future;
    unawaited(() async {
      try {
        try {
          await cancelCapture();
          await participant.setScreenShareEnabled(false);
        } finally {
          await releaseService();
        }
        completion.complete();
      } catch (error, stack) {
        completion.completeError(error, stack);
      } finally {
        _stopInFlight = null;
      }
    }());
    return completion.future;
  }

  Future<void> releaseService() async {
    if (!_isAndroid || !_ownsService) return;

    await _disableBackground();

    _ownsService = _isBackgroundEnabled();
    if (!_ownsService) {
      _serviceOwnerEpoch = null;
    }
  }

  Future<void> close() async {
    _closed = true;
    await cancelCapture();
    await releaseService();
  }
}
