import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syntrace/features/chat/presentation/widgets/jarvis_welcome.dart';
import 'package:syntrace/features/chat/presentation/widgets/chat_history_drawer.dart';
import 'package:syntrace/features/chat/data/models/chat_session.dart';

void main() {
  testWidgets('Jarvis welcome preserves exact prompt on narrow screen', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(320, 600));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    String? sent;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: JarvisWelcome(onPrompt: (value) => sent = value)),
      ),
    );
    expect(tester.takeException(), isNull);
    await tester.ensureVisible(find.text('Understand project progress'));
    await tester.tap(find.text('Understand project progress'));
    expect(sent, JarvisWelcome.prompts.first.$3);
  });
  testWidgets('history search filters actual supplied sessions', (
    tester,
  ) async {
    final sessions = [
      ChatSession(id: '1', title: 'Planning', lastMessageAt: DateTime.now()),
      ChatSession(id: '2', title: 'Delivery', lastMessageAt: DateTime.now()),
    ];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ChatHistoryPanel(
            sessions: sessions,
            onNewChat: () {},
            onSessionTap: (_) {},
          ),
        ),
      ),
    );
    await tester.enterText(find.byType(TextField), 'delivery');
    await tester.pump();
    expect(find.text('Planning'), findsNothing);
    expect(find.text('Delivery'), findsOneWidget);
  });
}
