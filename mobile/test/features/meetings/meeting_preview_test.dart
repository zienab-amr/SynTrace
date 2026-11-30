import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:syntrace/features/chat/presentation/widgets/message_bubble.dart';
import '../../../tool/meeting_preview.dart' as preview;

void main() {
  testWidgets('a sample user can start live help from the meeting home', (
    tester,
  ) async {
    preview.showPreview();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Online meeting'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Start live meeting'));
    await tester.pumpAndSettle();
    expect(find.text('Sample project'), findsOneWidget);
    await tester.tap(find.text('Start live help'));
    await tester.pumpAndSettle();

    for (final question in ['What is missing?', 'How do I ask that?']) {
      await tester.enterText(find.byType(TextField), question);
      await tester.pump();
      await tester.tap(find.byIcon(Icons.arrow_upward_rounded));
      await tester.pumpAndSettle();
    }
    final messages = tester
        .widgetList<MessageBubble>(find.byType(MessageBubble))
        .map((bubble) => bubble.message.content)
        .toList();
    expect(messages, hasLength(4));
    expect(messages.last, contains('What is missing?'));
    await tester.scrollUntilVisible(find.text('Meeting transcript'), -200, scrollable: find.byType(Scrollable).first);
    await tester.tap(find.text('Meeting transcript'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, 'Transcript so far'),
      'Discuss PDF export.',
    );
    await tester.tap(find.text('Get help'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Who will confirm'), findsOneWidget);
  });
}
