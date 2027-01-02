/// The first permission response can arrive before APNs registration finishes.
/// Never retain a token, block the UI or continue after a session switch.
Future<bool> waitForApns({
  required Future<String?> Function() readToken,
  required bool Function() isCurrent,
  Future<void> Function(Duration)? sleep,
}) async {
  for (final ms in const [0, 250, 500, 1000, 2000]) {
    if (!isCurrent()) return false;
    if (ms > 0) {
      final delay = Duration(milliseconds: ms);
      if (sleep == null) {
        await Future<void>.delayed(delay);
      } else {
        await sleep(delay);
      }
    }
    if (!isCurrent()) return false;
    final token = await readToken();
    if (!isCurrent()) return false;
    if (token != null && token.isNotEmpty) return true;
  }
  return false;
}
