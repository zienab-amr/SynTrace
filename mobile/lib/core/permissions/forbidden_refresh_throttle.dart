/// A repeated resource denial is not evidence that the grant snapshot changed.
/// Bound automatic refreshes so remounting a denied page cannot create a tight loop.
class ForbiddenRefreshThrottle {
  ForbiddenRefreshThrottle({this.interval = const Duration(seconds: 15)});
  final Duration interval;
  int? _generation;
  Duration? _lastAccepted;

  bool accept(int generation, Duration elapsed) {
    if (_generation != generation) {
      _generation = generation;
      _lastAccepted = null;
    }
    final last = _lastAccepted;
    if (last != null && elapsed - last < interval) return false;
    _lastAccepted = elapsed;
    return true;
  }

  void reset() {
    _generation = null;
    _lastAccepted = null;
  }
}
