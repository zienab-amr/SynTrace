import 'package:flutter_test/flutter_test.dart';
import 'package:syntrace/core/cache/cache_authorization_fence.dart';
import 'package:syntrace/core/cache/cache_scope.dart';
import 'package:syntrace/core/cache/cache_session.dart';
import 'package:syntrace/core/cache/cache_session_guard.dart';
import 'package:syntrace/core/services/current_user_service.dart';
import 'package:syntrace/core/models/user_model.dart';

void main() {
  const scope = CacheScope(tenantId: 't-1', userId: 'u-1');

  setUp(() {
    CurrentUserService.instance.userNotifier.value = const UserModel(
      id: 'u-1',
      name: 'Demo User',
      email: 'demo@syntrace.test',
      tenantId: 't-1',
      role: UserRole.admin,
    );
    CacheSession.instance.activate();
    CacheAuthorizationFence.instance
      ..enable()
      ..reset();
  });

  tearDown(() {
    CacheSession.instance.invalidate();
    CurrentUserService.instance.userNotifier.value = null;
  });

  test(
    'unchanged revision keeps CacheSessionGuard valid during background revalidation',
    () {
      final fence = CacheAuthorizationFence.instance;
      final gen = CacheSession.instance.generation;

      final attempt1 = fence.begin(scope, gen);
      expect(fence.prepare(attempt1, 'rev-1'), isTrue);
      fence.confirm(attempt1, 'rev-1');

      final activeMeetingGuard = CacheSessionGuard.capture(scope);
      expect(activeMeetingGuard.isValid, isTrue);

      // Routine resume revalidation (revalidateResources: false) does NOT call suspend(revoke: true).
      fence.suspend(revoke: false);
      final attempt2 = fence.begin(scope, gen);
      expect(fence.prepare(attempt2, 'rev-1'), isFalse);
      fence.confirm(attempt2, 'rev-1');

      expect(activeMeetingGuard.isValid, isTrue);
    },
  );

  test('changed revision immediately invalidates active meeting guard', () {
    final fence = CacheAuthorizationFence.instance;
    final gen = CacheSession.instance.generation;

    final attempt1 = fence.begin(scope, gen);
    fence.prepare(attempt1, 'rev-1');
    fence.confirm(attempt1, 'rev-1');

    final activeMeetingGuard = CacheSessionGuard.capture(scope);
    expect(activeMeetingGuard.isValid, isTrue);

    final attempt2 = fence.begin(scope, gen);
    expect(fence.prepare(attempt2, 'rev-2'), isTrue);
    expect(activeMeetingGuard.isValid, isFalse);
  });

  test('403 forbidden revoke immediately invalidates active meeting guard', () {
    final fence = CacheAuthorizationFence.instance;
    final gen = CacheSession.instance.generation;

    final attempt = fence.begin(scope, gen);
    fence.prepare(attempt, 'rev-1');
    fence.confirm(attempt, 'rev-1');

    final activeMeetingGuard = CacheSessionGuard.capture(scope);
    expect(activeMeetingGuard.isValid, isTrue);

    fence.suspend(revoke: true);
    expect(activeMeetingGuard.isValid, isFalse);
  });
}
