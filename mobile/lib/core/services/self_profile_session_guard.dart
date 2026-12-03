import 'package:syntrace/core/cache/cache_scope.dart';
import 'package:syntrace/core/cache/cache_session.dart';

/// Own profile access is authenticated, not dependent on feature grants.
/// Account switches, logout and a new session still invalidate all requests.
class SelfProfileSessionGuard {
  final CacheScope scope;
  final int generation;

  const SelfProfileSessionGuard._(this.scope, this.generation);

  factory SelfProfileSessionGuard.capture(CacheScope scope) {
    final guard = SelfProfileSessionGuard._(
      scope,
      CacheSession.instance.generation,
    );
    guard.ensureValid();
    return guard;
  }

  bool get isValid =>
      CacheSession.instance.isValid(scope: scope, generation: generation);

  void ensureValid() {
    if (!isValid) throw StateError('Profile session changed.');
  }
}
