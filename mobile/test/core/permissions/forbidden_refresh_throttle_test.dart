import 'package:flutter_test/flutter_test.dart';
import 'package:syntrace/core/permissions/forbidden_refresh_throttle.dart';

void main() {
  test(
    'repeated resource denial cannot immediately trigger another refresh',
    () {
      final throttle = ForbiddenRefreshThrottle();
      expect(throttle.accept(1, Duration.zero), isTrue);
      expect(throttle.accept(1, const Duration(milliseconds: 250)), isFalse);
      expect(throttle.accept(1, const Duration(seconds: 14)), isFalse);
      expect(throttle.accept(1, const Duration(seconds: 15)), isTrue);
    },
  );
  test('new session is not throttled by a previous account', () {
    final throttle = ForbiddenRefreshThrottle();
    expect(throttle.accept(1, Duration.zero), isTrue);
    expect(throttle.accept(2, const Duration(milliseconds: 1)), isTrue);
  });
  test('explicit reset releases a previous denial window', () {
    final throttle = ForbiddenRefreshThrottle();
    expect(throttle.accept(1, Duration.zero), isTrue);
    throttle.reset();
    expect(throttle.accept(1, const Duration(milliseconds: 1)), isTrue);
  });
}
