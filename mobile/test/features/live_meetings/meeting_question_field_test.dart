import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syntrace/features/live_meetings/presentation/widgets/copilot/meeting_question_field.dart';

void main() {
  for (final key in [
    LogicalKeyboardKey.enter,
    LogicalKeyboardKey.numpadEnter,
  ]) {
    testWidgets('physical $key submits once without newline', (tester) async {
      final controller = TextEditingController();
      var sends = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MeetingQuestionField(
              controller: controller,
              onSend: () => sends++,
            ),
          ),
        ),
      );
      await tester.enterText(find.byType(TextField), 'Hi');
      await tester.sendKeyEvent(key);
      await tester.pump();
      expect(sends, 1);
      expect(controller.text, 'Hi');
      await tester.pumpWidget(const SizedBox.shrink());
      controller.dispose();
    });
  }
  testWidgets('IME send submits once', (tester) async {
    final controller = TextEditingController();
    var sends = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MeetingQuestionField(
            controller: controller,
            onSend: () => sends++,
          ),
        ),
      ),
    );
    await tester.enterText(find.byType(TextField), 'Hi');
    await tester.testTextInput.receiveAction(TextInputAction.send);
    await tester.pump();
    expect(sends, 1);
    expect(controller.text, 'Hi');
    await tester.pumpWidget(const SizedBox.shrink());
    controller.dispose();
  });
}
