import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syntrace/core/permissions/capture_prompt_lifecycle_policy.dart';

void main() {
  late CapturePromptLifecyclePolicy policy;
  setUp(() => policy = CapturePromptLifecyclePolicy());
  bool event(AppLifecycleState state, int seconds, {bool verified = true}) =>
      policy.shouldRefresh(
        state,
        Duration(seconds: seconds),
        verified: verified,
      );

  test('ordinary inactive resume still refreshes', () {
    event(AppLifecycleState.inactive, 1);
    expect(event(AppLifecycleState.resumed, 2), isTrue);
  });
  test(
    'capture dialog preserves fence once including early platform result',
    () {
      final prompt = policy.begin();
      event(AppLifecycleState.inactive, 1);
      policy.end(prompt);
      expect(event(AppLifecycleState.resumed, 2), isFalse);
      expect(event(AppLifecycleState.resumed, 3), isTrue);
    },
  );
  test(
    'capture dialog returning before platform result also preserves fence',
    () {
      final prompt = policy.begin();
      event(AppLifecycleState.inactive, 1);
      expect(event(AppLifecycleState.resumed, 2), isFalse);
      event(AppLifecycleState.inactive, 3);
      expect(event(AppLifecycleState.resumed, 4), isTrue);
      policy.end(prompt);
    },
  );
  for (final state in [
    AppLifecycleState.hidden,
    AppLifecycleState.paused,
    AppLifecycleState.detached,
  ]) {
    test('$state requires refresh even during capture dialog', () {
      final prompt = policy.begin();
      event(AppLifecycleState.inactive, 1);
      event(state, 2);
      policy.end(prompt);
      expect(event(AppLifecycleState.resumed, 3), isTrue);
    });
  }
  test('long inactivity requires refresh', () {
    final prompt = policy.begin();
    event(AppLifecycleState.inactive, 1);
    policy.end(prompt);
    expect(event(AppLifecycleState.resumed, 32), isTrue);
  });
  test('unverified authorization requires refresh', () {
    final prompt = policy.begin();
    event(AppLifecycleState.inactive, 1);
    policy.end(prompt);
    expect(event(AppLifecycleState.resumed, 2, verified: false), isTrue);
  });
  test('session reset prevents preservation', () {
    final prompt = policy.begin();
    event(AppLifecycleState.inactive, 1);
    policy.reset();
    policy.end(prompt);
    expect(event(AppLifecycleState.resumed, 2), isTrue);
  });
  test(
    'capture permission without inactive event never suppresses refresh',
    () {
      final prompt = policy.begin();
      policy.end(prompt);
      expect(event(AppLifecycleState.resumed, 2), isTrue);
    },
  );
}
