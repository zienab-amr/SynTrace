import 'cache_scope.dart';

/// Memory-only authorization boundary for cached data. Authentication's
/// generation remains independent, so grant changes never sign out a user.
class CacheAuthorizationFence {
  CacheAuthorizationFence();
  static final instance = CacheAuthorizationFence();

  bool _enabled = false;
  bool _verified = false;
  bool _purgeRequired = true;
  CacheScope? _scope;
  int? _generation;
  String? _revision;
  int _epoch = 0;
  int _attempt = 0;

  int get epoch => _epoch;
  bool get enabled => _enabled;

  void enable() {
    if (_enabled) return;
    _enabled = true;
    reset();
  }

  void reset() {
    _epoch++;
    _attempt++;
    _scope = null;
    _generation = null;
    _revision = null;
    _verified = false;
    _purgeRequired = true;
  }

  void suspend({bool revoke = false}) {
    _verified = false;
    _attempt++;
    if (revoke) {
      _epoch++;
      _purgeRequired = true;
    }
  }

  int begin(CacheScope scope, int generation) {
    if (_scope != scope || _generation != generation) {
      reset();
      _scope = scope;
      _generation = generation;
    }
    _verified = false;
    return ++_attempt;
  }

  bool isCurrent(int attempt) => attempt == _attempt;

  /// Call before entering the serialized cache cleanup. A changed revision
  /// invalidates already captured guards even if the account has not changed.
  bool prepare(int attempt, String revision) {
    if (!isCurrent(attempt)) throw StateError('Authorization changed.');
    if (_revision != revision) _purgeRequired = true;
    if (_purgeRequired) _epoch++;
    return _purgeRequired;
  }

  /// Only call after the required cleanup has completed successfully.
  void confirm(int attempt, String revision) {
    if (!isCurrent(attempt)) throw StateError('Authorization changed.');
    _revision = revision;
    _purgeRequired = false;
    _verified = true;
  }

  bool canUse(CacheScope scope, int generation) =>
      !_enabled || (_verified && _scope == scope && _generation == generation);
}
