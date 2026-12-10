import 'package:flutter_test/flutter_test.dart';
import 'package:syntrace/features/chat/data/models/chat_session.dart';

void main() {
  test('server pin and title survive model round trip', () {
    final session = ChatSession.fromJson({
      'id': 'conversation-1',
      'title': 'Renamed on server',
      'updatedAt': '2026-12-04T00:00:00Z',
      'isPinned': true,
    });
    expect(session.isPinned, isTrue);
    expect(session.title, 'Renamed on server');
    expect(ChatSession.fromJson(session.toJson()), session);
  });

  test('explicit unpin overrides old pin timestamp', () {
    final session = ChatSession.fromJson({
      'id': 'conversation-1',
      'updatedAt': '2026-12-04T00:00:00Z',
      'isPinned': false,
      'pinnedAt': '2026-12-03T00:00:00Z',
    });
    expect(session.isPinned, isFalse);
  });
}
