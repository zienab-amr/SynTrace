import 'package:flutter_test/flutter_test.dart';
import 'package:syntrace/core/cache/cache_authorization_fence.dart';
import 'package:syntrace/core/cache/cache_scope.dart';
import 'package:syntrace/core/realtime/notification_retry_gate.dart';

void main() {
  test('CacheAuthorizationFence does not rotate epoch when revision is unchanged', () {
    final fence = CacheAuthorizationFence()..enable();
    final scope = const CacheScope(userId: 'u1', tenantId: 't1');

    final a1 = fence.begin(scope, 1);
    fence.prepare(a1, 'rev-1');
    fence.confirm(a1, 'rev-1');
    final epochAfterFirstConfirm = fence.epoch;

    // Ordinary permission refresh returning the same revision.
    final a2 = fence.begin(scope, 1);
    final purgeNeeded = fence.prepare(a2, 'rev-1');
    fence.confirm(a2, 'rev-1');

    expect(purgeNeeded, isFalse);
    expect(fence.epoch, epochAfterFirstConfirm);

    // Retry gate remains intact because epoch did not change.
    var now = DateTime.utc(2026, 12, 17, 2, 0, 0);
    final gate = NotificationRetryGate(clock: () => now);
    gate.scheduleFailure();
    expect(
      gate.shouldDefer(sessionChanged: false, epochChanged: false),
      isTrue,
    );

    // Revision change legitimately rotates the epoch and resets the gate.
    final a3 = fence.begin(scope, 1);
    final purgeAfterChange = fence.prepare(a3, 'rev-2');
    fence.confirm(a3, 'rev-2');

    expect(purgeAfterChange, isTrue);
    expect(fence.epoch, greaterThan(epochAfterFirstConfirm));
    expect(
      gate.shouldDefer(sessionChanged: false, epochChanged: true),
      isFalse,
    );
    expect(gate.attempt, 0);
  });

  test('logout/reset rotates fence epoch and clears backoff immediately', () {
    final fence = CacheAuthorizationFence()..enable();
    final before = fence.epoch;
    fence.reset();
    expect(fence.epoch, greaterThan(before));

    final gate = NotificationRetryGate(
      clock: () => DateTime.utc(2026, 12, 17, 2, 0, 0),
    );
    gate.scheduleFailure();
    expect(
      gate.shouldDefer(sessionChanged: true, epochChanged: true),
      isFalse,
    );
    expect(gate.nextRetryAt, isNull);
  });
}
