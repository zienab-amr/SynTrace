import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syntrace/features/live_meetings/presentation/widgets/call/meeting_participant_grid.dart';
import 'package:syntrace/features/live_meetings/presentation/widgets/lobby/meeting_consent_card.dart';

void main() {
  for (final size in [const Size(390, 844), const Size(1440, 900)]) {
    testWidgets('Screen share has a larger stage at $size', (tester) async {
      await tester.binding.setSurfaceSize(size);
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MeetingParticipantGrid(
              itemCount: 3,
              focusedIndex: 1,
              itemBuilder: (_, i) => SizedBox.expand(key: ValueKey(i)),
            ),
          ),
        ),
      );
      final stage = tester.getSize(find.byKey(const ValueKey(1)));
      final other = tester.getSize(find.byKey(const ValueKey(0)));
      expect(
        stage.width * stage.height,
        greaterThan(other.width * other.height),
      );
      expect(find.byKey(const ValueKey(2)), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
  testWidgets('Consent remains explicit and supports refusal', (tester) async {
    bool? selection;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MeetingConsentCard(
            value: null,
            onChanged: (v) => selection = v,
          ),
        ),
      ),
    );
    expect(selection, isNull);
    await tester.tap(find.text('Join without consent'));
    expect(selection, isFalse);
    await tester.tap(find.text('Allow transcription'));
    expect(selection, isTrue);
  });
}
