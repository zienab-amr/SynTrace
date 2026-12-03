import 'package:shared_preferences/shared_preferences.dart';

/// Migration only. Conversation history is server-authoritative; do not store
/// private chat messages or conversation lists in unscoped preferences.
abstract final class ChatLocalStorageService {
  static Future<void> purgeLegacyHistory() async {
    final prefs = await SharedPreferences.getInstance();
    for (final key in prefs.getKeys().where(
      (key) =>
          key == 'cached_chat_sessions' ||
          key.startsWith('cached_chat_messages_'),
    )) {
      if (!await prefs.remove(key)) {
        throw StateError('Legacy conversation cleanup failed.');
      }
    }
  }
}
