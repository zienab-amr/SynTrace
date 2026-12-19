import 'signalr_config.dart';

/// Deterministic retry/backoff gate shared by [NotificationRuntime] so that
/// permission emissions or user-notifier events during an active outage do not
/// bypass the exponential backoff window and storm the negotiate endpoint.
class NotificationRetryGate {
  NotificationRetryGate({DateTime Function()? clock})
    : _clock = clock ?? DateTime.now;

  final DateTime Function() _clock;
  int _attempt = 0;
  DateTime? _nextRetryAt;

  int get attempt => _attempt;
  DateTime? get nextRetryAt => _nextRetryAt;

  /// Returns `true` if a reconnection attempt should be skipped because an
  /// active backoff window has not elapsed and neither session nor epoch changed.
  bool shouldDefer({
    required bool sessionChanged,
    required bool epochChanged,
  }) {
    if (sessionChanged || epochChanged) {
      reset();
      return false;
    }
    final deadline = _nextRetryAt;
    if (deadline == null) return false;
    return _clock().isBefore(deadline);
  }

  /// Advances the backoff schedule and returns the delay until the next retry.
  Duration scheduleFailure() {
    final delay = SignalRConfig.notificationRetryDelay(_attempt);
    _attempt++;
    _nextRetryAt = _clock().add(delay);
    return delay;
  }

  /// Resets failure count and clears any active backoff deadline.
  void reset() {
    _attempt = 0;
    _nextRetryAt = null;
  }
}
