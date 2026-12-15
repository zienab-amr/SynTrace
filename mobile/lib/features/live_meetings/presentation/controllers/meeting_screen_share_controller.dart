import 'package:flutter/foundation.dart';
import 'package:syntrace/core/permissions/permission_runtime.dart';
import 'package:flutter_background/flutter_background.dart';
import 'package:livekit_client/livekit_client.dart' as lk;

class MeetingScreenShareController {
  bool _ownsService = false;
  bool _closed = false;

  static bool get supported =>
      kIsWeb || defaultTargetPlatform == TargetPlatform.android;

  bool get _isAndroid =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  Future<bool> start(
    lk.LocalParticipant participant, {
    required bool Function() canContinue,
    required Future<bool> Function() verifyAccess,
  }) async {
    if (_closed || !supported || !canContinue()) {
      return false;
    }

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

      // A fresh server check is mandatory before publishing screen media,
      // even if the system dialog only caused a temporary focus change.
      if (!await verifyAccess() || _closed || !canContinue()) {
        await releaseService();
        return false;
      }
      await participant.setScreenShareEnabled(true);

      final published = participant.videoTrackPublications.any(
        (publication) =>
            publication.source == lk.TrackSource.screenShareVideo &&
            !publication.muted &&
            publication.track != null,
      );

      if (!published || _closed || !canContinue()) {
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
    await releaseService();
  }
}
