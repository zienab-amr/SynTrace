import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:syntrace/features/chat/presentation/widgets/message_bubble.dart';

import '../../../tool/meeting_preview.dart' as preview;

void main() {
  testWidgets('a sample user can start live help from the meeting home', (
    tester,
  ) async {
    preview.showPreview();
    await tester.pumpAndSettle();
    expect(find.text('Client follow-up: export changes'), findsOneWidget);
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
    // ListView lazily unmounts off-screen rows. Verify all four messages,
    // including the original question, by their stable conversation keys.
    final expected = <String>[
      'What is missing?',
      'Sample answer: Ask who owns acceptance criteria.',
      'How do I ask that?',
      'What is missing?',
    ];
    final scrollable = find.byType(Scrollable).first;
    for (var i = 3; i >= 0; i--) {
      final finder = find.byKey(ValueKey('$i'));
      await tester.scrollUntilVisible(
        finder,
        i == 3 ? 150 : -150,
        scrollable: scrollable,
      );
      expect(finder, findsOneWidget);
      final bubble = tester.widget<MessageBubble>(finder);
      expect(bubble.message.id, '$i');
      expect(
        bubble.message.content,
        i == 3 ? contains(expected[i]) : equals(expected[i]),
      );
    }

    await tester.scrollUntilVisible(
      find.text('Meeting transcript'),
      -200,
      scrollable: find.byType(Scrollable).first,
    );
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
