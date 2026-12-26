import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:syntrace/features/live_meetings/presentation/controllers/meeting_lifecycle_controller.dart';

void main() {
  test(
    'disconnectBounded returns false within timeout when disconnect hangs permanently',
    () async {
      final lifecycle = MeetingLifecycleController();
      final never = Completer<void>();
      var releaseCalls = 0;

      final completed = await lifecycle.disconnectBounded(
        disconnectRoom: () => never.future,
        releaseMedia: () async {
          releaseCalls++;
        },
        timeout: const Duration(milliseconds: 50),
      );

      expect(completed, isFalse);
      expect(lifecycle.hasPendingDisconnect, isTrue);
      // Repeated attempt also returns boundedly rather than hanging forever.
      final retryCompleted = await lifecycle.disconnectBounded(
        disconnectRoom: () => never.future,
        releaseMedia: () async {
          releaseCalls++;
        },
        timeout: const Duration(milliseconds: 50),
      );
      expect(retryCompleted, isFalse);
      expect(releaseCalls, 0);

      // Unblock detached cleanup cleanly at end of test.
      never.complete();
      await Future<void>.delayed(Duration.zero);
      expect(releaseCalls, 1);
      expect(lifecycle.hasPendingDisconnect, isFalse);
    },
  );

  test(
    'disconnectBounded returns true when cleanup finishes within bound',
    () async {
      final lifecycle = MeetingLifecycleController();
      var disconnected = false;
      var released = false;

      final completed = await lifecycle.disconnectBounded(
        disconnectRoom: () async {
          disconnected = true;
        },
        releaseMedia: () async {
          released = true;
        },
        timeout: const Duration(seconds: 1),
      );

      expect(completed, isTrue);
      expect(disconnected, isTrue);
      expect(released, isTrue);
      expect(lifecycle.hasPendingDisconnect, isFalse);
    },
  );

  test(
    'detached hung cleanup on old room does not affect new room lifecycle controller',
    () async {
      final oldRoom = MeetingLifecycleController();
      final newRoom = MeetingLifecycleController();
      final hung = Completer<void>();

      final oldDone = await oldRoom.disconnectBounded(
        disconnectRoom: () => hung.future,
        releaseMedia: () async {},
        timeout: const Duration(milliseconds: 40),
      );
      expect(oldDone, isFalse);

      final newDone = await newRoom.disconnectBounded(
        disconnectRoom: () async {},
        releaseMedia: () async {},
        timeout: const Duration(seconds: 1),
      );
      expect(newDone, isTrue);

      hung.complete();
      await Future<void>.delayed(Duration.zero);
      expect(oldRoom.hasPendingDisconnect, isFalse);
    },
  );
}
