import 'dart:async';

/// Only schedules status GETs. A lost watch must not leave the 20s safety
/// timer in charge. Back off after two early checks to limit idle traffic.
class MeetingFinalizationPoll {
  MeetingFinalizationPoll(this._read);

  final void Function() _read;
  Timer? _timer;
  int _earlyChecks = 0;

  void schedule({required bool watching, bool failedRead = false}) {
    cancel();
    if (watching) _earlyChecks = 0;
    final Duration delay;
    if (failedRead) {
      delay = const Duration(seconds: 5);
    } else if (watching) {
      delay = const Duration(seconds: 20);
    } else if (_earlyChecks < 2) {
      delay = const Duration(seconds: 2);
    } else {
      delay = const Duration(seconds: 5);
    }
    _timer = Timer(delay, () {
      _timer = null;
      if (!watching && !failedRead) _earlyChecks++;
      _read();
    });
  }

  void cancel() {
    _timer?.cancel();
    _timer = null;
  }
}
