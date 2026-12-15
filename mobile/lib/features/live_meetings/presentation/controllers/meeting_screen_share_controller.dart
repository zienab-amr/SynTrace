import 'package:flutter/foundation.dart';
import 'package:syntrace/core/permissions/permission_runtime.dart';
import 'package:flutter_background/flutter_background.dart';
import 'package:livekit_client/livekit_client.dart' as lk;

class MeetingScreenShareController {
  MeetingScreenShareController() : _capture = _startCapture;
  static Future<lk.LocalVideoTrack> _startCapture() {
    if (!supported) throw UnsupportedError('Screen capture unavailable');
    return lk.LocalVideoTrack.createScreenShareTrack();
  }

  @visibleForTesting
  MeetingScreenShareController.withCapture(this._capture);
  final Future<lk.LocalVideoTrack> Function() _capture;
  bool _ownsService = false;
  bool _closed = false;
  int _epoch = 0;
  lk.LocalVideoTrack? _display;
  lk.LocalVideoTrack? get display => _display;

  // An unpublished display track is invisible to Room.disconnect(). Keep
  // ownership across capture, permission verification and publication.
  Future<void> cancelCapture() async {
    _epoch++;
    final display = _display;
    _display = null;
    if (display != null) await stopLocalCapture(display);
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
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  Future<bool> start(
    lk.LocalParticipant participant, {
    required bool Function() canContinue,
    required Future<bool> Function() verifyAccess,
  }) async {
    if (_closed || !canContinue()) {
      return false;
    }

    final attempt = ++_epoch;
    bool valid() => !_closed && attempt == _epoch && canContinue();
    try {
      if (_isAndroid) {
        // Required by LiveKit Android media projection integration.
        final granted = await PermissionRuntime.instance
            .requestCapturePermission(
              // ignore: experimental_member_use
              () => lk.Hardware.instance.requestCapturePermission(),
            );

        if (!granted || _closed || !canContinue()) {
          return false;
        }

        final initialized = await FlutterBackground.initialize(
          androidConfig: const FlutterBackgroundAndroidConfig(
            notificationTitle: 'SynTrace screen sharing',
            notificationText: 'Your screen is being shared in a meeting.',
            shouldRequestBatteryOptimizationsOff: false,
            enableWifiLock: false,
            showBadge: false,
          ),
        );

        if (!initialized || _closed || !canContinue()) {
          return false;
        }

        if (FlutterBackground.isBackgroundExecutionEnabled) {
          throw StateError('Another background service is active.');
        }

        _ownsService = await FlutterBackground.enableBackgroundExecution();

        if (!_ownsService) {
          return false;
        }
      }

      if (_closed || !canContinue()) {
        await releaseService();
        return false;
      }

      // getDisplayMedia needs a user gesture. Acquire locally in the click
      // handler, then recheck the exact meeting before publishing any pixels.
      late lk.LocalVideoTrack track;
      await PermissionRuntime.instance.requestCapturePermission(() async {
        track = await _capture();
        return true;
      });
      if (!valid()) {
        await stopLocalCapture(track);
        await releaseService();
        return false;
      }
      _display = track;
      if (!await verifyAccess() || !valid()) {
        await cancelCapture();
        await releaseService();
        return false;
      }
      await participant.publishVideoTrack(track);

      final published = participant.videoTrackPublications.any(
        (publication) =>
            publication.source == lk.TrackSource.screenShareVideo &&
            !publication.muted &&
            identical(publication.track, track),
      );

      if (!published || !valid()) {
        await stop(participant);
        return false;
      }

      return true;
    } catch (_) {
      try {
        await stop(participant);
      } catch (_) {
        // The room lifecycle owns final track cleanup.
      }

      rethrow;
    }
  }

  Future<void> stop(lk.LocalParticipant participant) async {
    try {
      await cancelCapture();
      await participant.setScreenShareEnabled(false);
    } finally {
      await releaseService();
    }
  }

  Future<void> releaseService() async {
    if (!_isAndroid || !_ownsService) return;

    await FlutterBackground.disableBackgroundExecution();

    _ownsService = FlutterBackground.isBackgroundExecutionEnabled;
  }

  Future<void> close() async {
    _closed = true;
    await cancelCapture();
    await releaseService();
  }
}
