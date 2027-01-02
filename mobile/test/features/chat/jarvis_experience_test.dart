import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syntrace/features/chat/presentation/widgets/chat_input.dart';
import 'package:syntrace/features/chat/presentation/widgets/jarvis_welcome.dart';

void main() {
  testWidgets('Send button is labelled and preserves rejected draft', (
    tester,
  ) async {
    var calls = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ChatInput(
            onSend: (text, quotes) async {
              calls++;
              return false;
            },
          ),
        ),
      ),
    );
    await tester.enterText(find.byType(TextField), 'Review the evidence');
    await tester.pump();
    await tester.tap(find.byTooltip('Send message'));
    await tester.pump();
    expect(calls, 1);
    expect(find.text('Review the evidence'), findsOneWidget);
  });

  testWidgets('Quote preview is bounded and can be cleared', (tester) async {
    await tester.binding.setSurfaceSize(const Size(320, 640));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final key = GlobalKey<ChatInputState>();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ChatInput(key: key, onSend: (_, _) async => true),
        ),
      ),
    );
    for (var i = 0; i < 5; i++) {
      key.currentState!.addQuote('Excerpt $i: ${List.filled(180, 'a').join()}');
    }
    await tester.pump();
    final preview = find.byKey(const ValueKey('chat-quote-preview'));
    expect(tester.getSize(preview).height, lessThanOrEqualTo(112));
    expect(tester.takeException(), isNull);
    await tester.tap(find.byTooltip('Remove all excerpts'));
    await tester.pump();
    expect(preview, findsNothing);
  });

  testWidgets('Welcome supports dark theme and large text without overflow', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(320, 600));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    String? chosen;
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: MediaQuery(
          data: const MediaQueryData(
            size: Size(320, 600),
            textScaler: TextScaler.linear(1.5),
            disableAnimations: true,
          ),
          child: Scaffold(
            body: JarvisWelcome(onPrompt: (value) => chosen = value),
          ),
        ),
      ),
    );
    await tester.ensureVisible(find.text('Understand project progress'));
    await tester.tap(find.text('Understand project progress'));
    expect(chosen, JarvisWelcome.prompts.first.$3);
    expect(tester.takeException(), isNull);
  });
}
