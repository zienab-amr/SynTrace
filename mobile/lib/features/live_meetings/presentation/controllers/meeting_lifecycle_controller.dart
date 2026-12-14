import 'dart:async';

class MeetingLifecycleController {
  final Stopwatch connectedDuration = Stopwatch();

  Future<void>? _disconnectInFlight;

  bool _closing = false;
  bool _disposed = false;

  bool get isClosing => _closing;
  bool get isDisposed => _disposed;
  bool get canAct => !_closing && !_disposed;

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
        _disconnectInFlight = null;
      }
    }());

    return completer.future;
  }

  void dispose() {
    _disposed = true;
    _closing = true;
    connectedDuration.stop();
  }
}
