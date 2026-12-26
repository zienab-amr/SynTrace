import 'package:flutter_test/flutter_test.dart';
import 'package:syntrace/core/realtime/notification_retry_gate.dart';

void main() {
  group('NotificationRetryGate', () {
    test('defers permission-driven reconciles until backoff expires', () {
      var now = DateTime.utc(2026, 12, 17, 1, 0, 0);
      final gate = NotificationRetryGate(clock: () => now);

      expect(
        gate.shouldDefer(sessionChanged: false, epochChanged: false),
        isFalse,
      );

      final firstDelay = gate.scheduleFailure();
      expect(firstDelay, const Duration(seconds: 15));
      expect(gate.attempt, 1);

      // Permission emission 1s later must NOT bypass the retry deadline.
      now = now.add(const Duration(seconds: 1));
      expect(
        gate.shouldDefer(sessionChanged: false, epochChanged: false),
        isTrue,
      );

      // Still blocked at 14s.
      now = now.add(const Duration(seconds: 13));
      expect(
        gate.shouldDefer(sessionChanged: false, epochChanged: false),
        isTrue,
      );

      // Permitted once 15s elapsed.
      now = now.add(const Duration(seconds: 1));
      expect(
        gate.shouldDefer(sessionChanged: false, epochChanged: false),
        isFalse,
      );
    });

    test('advances backoff exponentially and caps at 5 minutes', () {
      var now = DateTime.utc(2026, 12, 17, 1, 0, 0);
      final gate = NotificationRetryGate(clock: () => now);

      final delays = [for (var i = 0; i < 8; i++) gate.scheduleFailure()];
      expect(delays, const [
        Duration(seconds: 15),
        Duration(seconds: 30),
        Duration(minutes: 1),
        Duration(minutes: 2),
        Duration(minutes: 4),
        Duration(minutes: 5),
        Duration(minutes: 5),
        Duration(minutes: 5),
      ]);
    });

    test('session generation or authorization epoch change clears gate', () {
      var now = DateTime.utc(2026, 12, 17, 1, 0, 0);
      final gate = NotificationRetryGate(clock: () => now);

      gate.scheduleFailure();
      expect(
        gate.shouldDefer(sessionChanged: false, epochChanged: false),
        isTrue,
      );

      // Session change resets immediately.
      expect(
        gate.shouldDefer(sessionChanged: true, epochChanged: false),
        isFalse,
      );
      expect(gate.attempt, 0);
      expect(gate.nextRetryAt, isNull);

      gate.scheduleFailure();
      expect(
        gate.shouldDefer(sessionChanged: false, epochChanged: false),
        isTrue,
      );

      // Epoch change resets immediately.
      expect(
        gate.shouldDefer(sessionChanged: false, epochChanged: true),
        isFalse,
      );
      expect(gate.attempt, 0);
      expect(gate.nextRetryAt, isNull);
    });

    test('reset clears failure counter and active deadline', () {
      final now = DateTime.utc(2026, 12, 17, 1, 0, 0);
      final gate = NotificationRetryGate(clock: () => now);

      gate.scheduleFailure();
      gate.scheduleFailure();
      expect(gate.attempt, 2);

      gate.reset();
      expect(gate.attempt, 0);
      expect(gate.nextRetryAt, isNull);
      expect(
        gate.shouldDefer(sessionChanged: false, epochChanged: false),
        isFalse,
      );
    });
  });
}
