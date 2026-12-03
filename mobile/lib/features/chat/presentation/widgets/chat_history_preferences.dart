import 'package:syntrace/features/chat/data/models/chat_session.dart';

/// View-local preferences; never cache conversation titles outside the account.
class ChatHistoryPreferences {
  final _pinned = <String>{};
  final _titles = <String, String>{};
  bool isPinned(String id) => _pinned.contains(id);
  String title(ChatSession session) => _titles[session.id] ?? session.title;
  void togglePin(String id) {
    if (!_pinned.remove(id)) _pinned.add(id);
  }

  void rename(String id, String value) {
    final clean = value.trim();
    if (clean.isNotEmpty && clean.length <= 80) _titles[id] = clean;
  }

  void retain(Iterable<String> ids) {
    final available = ids.toSet();
    _pinned.retainAll(available);
    _titles.removeWhere((id, _) => !available.contains(id));
  }

  void clear() {
    _pinned.clear();
    _titles.clear();
  }
}
