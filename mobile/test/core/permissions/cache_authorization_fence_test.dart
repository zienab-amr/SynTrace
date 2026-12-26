import 'package:flutter_test/flutter_test.dart';
import 'package:syntrace/core/cache/cache_authorization_fence.dart';
import 'package:syntrace/core/cache/cache_scope.dart';

void main() {
  const account = CacheScope(tenantId: 'tenant', userId: 'employee');
  const other = CacheScope(tenantId: 'tenant', userId: 'other');
  late CacheAuthorizationFence fence;
  setUp(() {
    fence = CacheAuthorizationFence()..enable();
  });

  test('startup denies cache until first snapshot and purge are confirmed', () {
    expect(fence.canUse(account, 1), isFalse);
    final attempt = fence.begin(account, 1);
    expect(fence.prepare(attempt, 'r1'), isTrue);
    expect(fence.canUse(account, 1), isFalse);
    fence.confirm(attempt, 'r1');
    expect(fence.canUse(account, 1), isTrue);
    expect(fence.canUse(other, 1), isFalse);
    expect(fence.canUse(account, 2), isFalse);
  });
  test('unchanged revision does not purge or rotate the data epoch', () {
    final first = fence.begin(account, 1);
    fence.prepare(first, 'r1');
    fence.confirm(first, 'r1');
    final epoch = fence.epoch;
    fence.suspend();
    final next = fence.begin(account, 1);
    expect(fence.canUse(account, 1), isFalse);
    expect(fence.prepare(next, 'r1'), isFalse);
    expect(fence.epoch, epoch);
    fence.confirm(next, 'r1');
    expect(fence.canUse(account, 1), isTrue);
  });
  test('changed revision rotates data epoch before allowing cache again', () {
    final first = fence.begin(account, 1);
    fence.prepare(first, 'r1');
    fence.confirm(first, 'r1');
    final epoch = fence.epoch;
    final next = fence.begin(account, 1);
    expect(fence.prepare(next, 'r2'), isTrue);
    expect(fence.epoch, greaterThan(epoch));
    expect(fence.canUse(account, 1), isFalse);
    fence.confirm(next, 'r2');
    expect(fence.canUse(account, 1), isTrue);
  });
  test('403 invalidates old guards even when server revision is unchanged', () {
    final first = fence.begin(account, 1);
    fence.prepare(first, 'r1');
    fence.confirm(first, 'r1');
    final epoch = fence.epoch;
    fence.suspend(revoke: true);
    expect(fence.epoch, greaterThan(epoch));
    expect(fence.canUse(account, 1), isFalse);
    final next = fence.begin(account, 1);
    expect(fence.prepare(next, 'r1'), isTrue);
  });
  test('stale verification cannot authorize the new account', () {
    final old = fence.begin(account, 1);
    final next = fence.begin(other, 2);
    expect(fence.isCurrent(old), isFalse);
    expect(() => fence.confirm(old, 'old'), throwsStateError);
    expect(fence.prepare(next, 'new'), isTrue);
    fence.confirm(next, 'new');
    expect(fence.canUse(account, 1), isFalse);
    expect(fence.canUse(other, 2), isTrue);
  });
  test('failed cleanup or refresh leaves cache blocked and purge pending', () {
    final first = fence.begin(account, 1);
    fence.prepare(first, 'r1');
    fence.suspend();
    expect(fence.canUse(account, 1), isFalse);
    final next = fence.begin(account, 1);
    expect(fence.prepare(next, 'r1'), isTrue);
    fence.reset();
    expect(() => fence.confirm(next, 'r1'), throwsStateError);
  });
}
