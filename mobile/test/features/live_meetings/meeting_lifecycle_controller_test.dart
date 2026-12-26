import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:syntrace/features/live_meetings/presentation/controllers/meeting_lifecycle_controller.dart';

void main() {
  group('MeetingLifecycleController', () {
    late MeetingLifecycleController lifecycle;

    setUp(() {
      lifecycle = MeetingLifecycleController();
    });

    tearDown(() {
      lifecycle.dispose();
    });

    test('prevents duplicate closing operations', () {
      expect(lifecycle.beginClosing(), isTrue);
      expect(lifecycle.beginClosing(), isFalse);
      expect(lifecycle.canAct, isFalse);
    });

    test('can recover after a failed closing operation', () {
      lifecycle.beginClosing();
      lifecycle.finishClosing();

      expect(lifecycle.canAct, isTrue);
    });

    test('shares one disconnect operation between callers', () async {
      final pending = Completer<void>();

      var disconnects = 0;
      var cleanups = 0;

      Future<void> disconnectRoom() {
        disconnects++;
        return pending.future;
      }

      Future<void> releaseMedia() async {
        cleanups++;
      }

      final first = lifecycle.disconnect(
        disconnectRoom: disconnectRoom,
        releaseMedia: releaseMedia,
      );

      final second = lifecycle.disconnect(
        disconnectRoom: disconnectRoom,
        releaseMedia: releaseMedia,
      );

      expect(identical(first, second), isTrue);
      expect(disconnects, 1);

      pending.complete();

      await Future.wait([first, second]);

      expect(cleanups, 1);
    });

    test('releases media even when room disconnect fails', () async {
      var released = false;

      await expectLater(
        lifecycle.disconnect(
          disconnectRoom: () async {
            throw StateError('Disconnect failed');
          },
          releaseMedia: () async {
            released = true;
          },
        ),
        throwsStateError,
      );

      expect(released, isTrue);
    });

    test('allows cleanup retry after failure', () async {
      await expectLater(
        lifecycle.disconnect(
          disconnectRoom: () async {
            throw StateError('Temporary failure');
          },
          releaseMedia: () async {},
        ),
        throwsStateError,
      );

      await lifecycle.disconnect(
        disconnectRoom: () async {},
        releaseMedia: () async {},
      );
    });

    test('timeout does not start duplicate media cleanup', () async {
      final pending = Completer<void>();
      var disconnects = 0;
      var cleanups = 0;

      Future<void> disconnectRoom() {
        disconnects++;
        return pending.future;
      }

      Future<void> releaseMedia() async {
        cleanups++;
      }

      final first = lifecycle.disconnect(
        disconnectRoom: disconnectRoom,
        releaseMedia: releaseMedia,
      );

      await expectLater(
        first.timeout(Duration.zero),
        throwsA(isA<TimeoutException>()),
      );

      final retry = lifecycle.disconnect(
        disconnectRoom: disconnectRoom,
        releaseMedia: releaseMedia,
      );

      expect(identical(first, retry), isTrue);
      expect(disconnects, 1);

      pending.complete();
      await retry;

      expect(cleanups, 1);
    });

    test('tracks only connected time', () {
      expect(lifecycle.connectedDuration.isRunning, isFalse);

      lifecycle.updateConnection(true);

      expect(lifecycle.connectedDuration.isRunning, isTrue);

      lifecycle.updateConnection(false);

      expect(lifecycle.connectedDuration.isRunning, isFalse);
    });

    test('closing stops timer and prevents restarting it', () {
      lifecycle.updateConnection(true);
      lifecycle.beginClosing();

      expect(lifecycle.connectedDuration.isRunning, isFalse);

      lifecycle.updateConnection(true);

      expect(lifecycle.connectedDuration.isRunning, isFalse);
    });

    test('disposed lifecycle cannot resume', () {
      lifecycle.updateConnection(true);
      lifecycle.dispose();

      lifecycle.finishClosing();
      lifecycle.updateConnection(true);

      expect(lifecycle.canAct, isFalse);
      expect(lifecycle.beginClosing(), isFalse);
      expect(lifecycle.connectedDuration.isRunning, isFalse);
    });
  });
}
