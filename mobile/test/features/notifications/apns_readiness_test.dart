import 'package:flutter_test/flutter_test.dart';
import 'package:syntrace/features/notifications/data/services/apns_readiness.dart';

void main() {
  test('APNs ready immediately avoids waiting', () async {
    final ready = await waitForApns(
      readToken: () async => 'ready',
      isCurrent: () => true,
      sleep: (_) async => fail('Unexpected delay'),
    );
    expect(ready, isTrue);
  });

  test('Permission response can precede APNs readiness', () async {
    var calls = 0;
    final delays = <int>[];
    final ready = await waitForApns(
      readToken: () async => ++calls == 3 ? 'ready' : null,
      isCurrent: () => true,
      sleep: (d) async => delays.add(d.inMilliseconds),
    );
    expect(ready, isTrue);
    expect(delays, [250, 500]);
  });

  test('An empty APNs token never starts FCM registration', () async {
    var calls = 0;
    final ready = await waitForApns(
      readToken: () async {
        calls++;
        return '';
      },
      isCurrent: () => true,
      sleep: (_) async {},
    );
    expect(ready, isFalse);
    expect(calls, 5);
  });

  test('Switching session during a retry prevents any further reads', () async {
    var current = true;
    var calls = 0;
    final ready = await waitForApns(
      readToken: () async {
        calls++;
        return null;
      },
      isCurrent: () => current,
      sleep: (_) async {
        current = false;
      },
    );
    expect(ready, isFalse);
    expect(calls, 1);
  });

  test('Ignore an in-flight token after access changes', () async {
    var current = true;
    final ready = await waitForApns(
      readToken: () async {
        current = false;
        return 'late';
      },
      isCurrent: () => current,
    );
    expect(ready, isFalse);
  });
}
