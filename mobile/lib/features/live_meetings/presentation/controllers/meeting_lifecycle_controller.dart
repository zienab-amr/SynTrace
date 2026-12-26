import 'dart:async';

class MeetingLifecycleController {
  final Stopwatch connectedDuration = Stopwatch();

  Future<void>? _disconnectInFlight;
  int _disconnectEpoch = 0;

  bool _closing = false;
  bool _disposed = false;

  bool get isClosing => _closing;
  bool get isDisposed => _disposed;
  bool get canAct => !_closing && !_disposed;
  bool get hasPendingDisconnect => _disconnectInFlight != null;

  bool beginClosing() {
    if (!canAct) return false;

    _closing = true;
    connectedDuration.stop();

    return true;
  }

  void finishClosing() {
    if (!_disposed) {
      _closing = false;
    }
  }

  void updateConnection(bool connected) {
    if (connected && canAct) {
      connectedDuration.start();
    } else {
      connectedDuration.stop();
    }
  }

  Future<void> disconnect({
    required Future<void> Function() disconnectRoom,
    required Future<void> Function() releaseMedia,
  }) {
    final current = _disconnectInFlight;

    if (current != null) return current;

    connectedDuration.stop();

    final epoch = ++_disconnectEpoch;
    final completer = Completer<void>();
    _disconnectInFlight = completer.future;

    unawaited(() async {
      try {
        try {
          await disconnectRoom();
        } finally {
          await releaseMedia();
        }

        completer.complete();
      } catch (error, stack) {
        completer.completeError(error, stack);
      } finally {
        if (_disconnectEpoch == epoch) {
          _disconnectInFlight = null;
        }
      }
    }());

    return completer.future;
  }

  /// Waits up to [timeout] for disconnect/cleanup. Returns true if cleanup
  /// completed within the bound, or false if the caller should proceed with
  /// a safe local exit while cleanup finishes detached in the background.
  Future<bool> disconnectBounded({
    required Future<void> Function() disconnectRoom,
    required Future<void> Function() releaseMedia,
    Duration timeout = const Duration(seconds: 6),
  }) async {
    try {
      await disconnect(
        disconnectRoom: disconnectRoom,
        releaseMedia: releaseMedia,
      ).timeout(timeout);
      return true;
    } on TimeoutException {
      return false;
    } catch (_) {
      return false;
    }
  }

  void dispose() {
    _disposed = true;
    _closing = true;
    connectedDuration.stop();
  }
}
