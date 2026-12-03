import 'package:flutter_test/flutter_test.dart';
import 'package:syntrace/features/chat/data/models/chat_session.dart';
import 'package:syntrace/features/chat/presentation/widgets/chat_history_preferences.dart';

void main() {
  test(
    'pin and rename only affect selected conversation and retain authorized IDs',
    () {
      final prefs = ChatHistoryPreferences();
      final a = ChatSession(
        id: 'a',
        title: 'First',
        lastMessageAt: DateTime(2026),
      );
      final b = ChatSession(
        id: 'b',
        title: 'Second',
        lastMessageAt: DateTime(2026),
      );
      prefs.togglePin(a.id);
      prefs.rename(a.id, '  Renamed  ');
      expect(prefs.title(a), 'Renamed');
      expect(prefs.title(b), 'Second');
      expect(prefs.isPinned(a.id), isTrue);
      expect(prefs.isPinned(b.id), isFalse);
      prefs.retain([b.id]);
      expect(prefs.isPinned(a.id), isFalse);
      expect(prefs.title(a), 'First');
      prefs.togglePin(b.id);
      prefs.clear();
      expect(prefs.isPinned(b.id), isFalse);
    },
  );
}
