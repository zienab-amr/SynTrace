import 'package:syntrace/core/cache/cache_scope.dart';
import 'package:syntrace/core/cache/cache_authorization_fence.dart';
import 'package:syntrace/core/cache/cache_session.dart';

class CacheSessionGuard {
  final CacheScope scope;
  final int generation;
  final int authorizationEpoch;
  final bool cacheWasAuthorized;

  const CacheSessionGuard._({
    required this.scope,
    required this.generation,
    required this.authorizationEpoch,
    required this.cacheWasAuthorized,
  });

  factory CacheSessionGuard.capture(CacheScope scope) {
    final guard = CacheSessionGuard._(
      scope: scope,
      generation: CacheSession.instance.generation,
      authorizationEpoch: CacheAuthorizationFence.instance.epoch,
      cacheWasAuthorized: CacheAuthorizationFence.instance.canUse(
        scope,
        CacheSession.instance.generation,
      ),
    );

    guard.ensureValid();

    return guard;
  }

  bool get isValid {
    return authorizationEpoch == CacheAuthorizationFence.instance.epoch &&
        CacheSession.instance.isValid(scope: scope, generation: generation);
  }

  void ensureValid() {
    if (!isValid) {
      throw StateError('The cache session is no longer active.');
    }
  }
}
