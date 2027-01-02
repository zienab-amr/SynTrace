import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syntrace/features/chat/data/models/chat_source_model.dart';
import 'package:syntrace/features/chat/data/models/chat_session.dart';
import 'package:syntrace/features/chat/presentation/widgets/chat_history_drawer.dart';

void main() {
  const url = 'https://example.atlassian.net/browse/DEMO-1';
  test('Jira citation shows an actual server title and retains its key', () {
    final source = ChatSourceModel.parseList([
      {'key': 'DEMO-1', 'url': url, 'title': 'Fix the login screen'},
    ]).single;
    expect(source.displayTitle, 'Fix the login screen');
    expect(source.key, 'DEMO-1');
    expect(source.hasTicketTitle, isTrue);
    expect(ChatSourceModel.fromJson(source.toJson()), source);
  });
  test('Legacy citation without a title uses the ticket key', () {
    const source = ChatSourceModel(key: 'DEMO-1', url: url);
    expect(source.displayTitle, 'DEMO-1');
    expect(source.hasTicketTitle, isFalse);
  });
  testWidgets('history delete action targets the selected conversation', (
    tester,
  ) async {
    final session = ChatSession(
      id: 'test-id',
      title: 'Test chat',
      lastMessageAt: DateTime(2026),
    );
    ChatSession? selected;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ChatHistoryPanel(
            sessions: [
              ChatSession(
                id: 'other-id',
                title: 'Other chat',
                lastMessageAt: DateTime(2026),
              ),
              session,
            ],
            onNewChat: () {},
            onSessionTap: (_) {},
            onDelete: (s) => selected = s,
          ),
        ),
      ),
    );
    await tester.tap(
      find.descendant(
        of: find.widgetWithText(ListTile, 'Test chat'),
        matching: find.byTooltip('Conversation actions'),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete conversation'));
    await tester.pumpAndSettle();
    expect(selected?.id, 'test-id');
  });
}
