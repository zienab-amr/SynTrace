import 'package:flutter/widgets.dart';

/// Only an explicitly requested capture dialog may preserve an existing
/// resource fence across a short inactive-only round trip. Backgrounding,
/// detachment, session changes, and every other resume still require refresh.
class CapturePromptLifecyclePolicy {
  static const maximumInactiveDuration = Duration(seconds: 30);
  Object? _prompt;
  bool _eligible = false;
  Duration? _inactiveAt;

  Object begin() {
    if (_prompt != null) {
      throw StateError('Capture permission already pending.');
    }
    _inactiveAt = null;
    _eligible = true;
    return _prompt = Object();
  }

  void end(Object prompt) {
    if (identical(_prompt, prompt)) _prompt = null;
    // A platform result can arrive just before the resumed event.
  }

  void reset() {
    _prompt = null;
    _eligible = false;
    _inactiveAt = null;
  }

  bool shouldRefresh(
    AppLifecycleState state,
    Duration now, {
    required bool verified,
  }) {
    switch (state) {
      case AppLifecycleState.inactive:
        if (_prompt != null && _eligible) _inactiveAt ??= now;
        return false;
      case AppLifecycleState.hidden:
      case AppLifecycleState.paused:
      case AppLifecycleState.detached:
        reset();
        return false;
      case AppLifecycleState.resumed:
        final inactiveAt = _inactiveAt;
        _eligible = false;
        _inactiveAt = null;
        return !(verified &&
            inactiveAt != null &&
            now >= inactiveAt &&
            now - inactiveAt <= maximumInactiveDuration);
    }
  }
}
