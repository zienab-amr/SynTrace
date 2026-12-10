import 'package:flutter_test/flutter_test.dart';
import 'package:syntrace/core/cache/cache_session.dart';

void main() {
  test('session invalidation cancels active requests only', () {
    final session = CacheSession.instance;
    session.activate();
    final active = session.trackRequest(null);
    final completed = session.trackRequest(null);
    session.releaseRequest(completed);
    session.invalidate();
    expect(active.isCancelled, isTrue);
    expect(completed.isCancelled, isFalse);
  });
}
