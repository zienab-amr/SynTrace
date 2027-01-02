import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syntrace/features/live_meetings/presentation/widgets/call/meeting_participant_grid.dart';

void main() {
  for (final size in [
    const Size(320, 640),
    const Size(390, 844),
    const Size(768, 1024),
    const Size(1440, 900),
  ]) {
    for (final count in [1, 2, 4, 12]) {
      testWidgets('Grid supports $count participants at $size', (tester) async {
        await tester.binding.setSurfaceSize(size);

        addTearDown(() => tester.binding.setSurfaceSize(null));

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: MeetingParticipantGrid(
                itemCount: count,
                itemBuilder: (_, index) =>
                    Card(child: Center(child: Text('Participant $index'))),
              ),
            ),
          ),
        );

        await tester.pump();

        expect(find.text('Participant 0'), findsOneWidget);

        expect(tester.takeException(), isNull);
      });
    }
  }
}
