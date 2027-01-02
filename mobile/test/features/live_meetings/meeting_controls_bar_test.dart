import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syntrace/features/live_meetings/presentation/widgets/call/meeting_controls_bar.dart';

void main() {
  Widget page({
    required bool connected,
    VoidCallback? onLeave,
    VoidCallback? onMic,
    VoidCallback? onParticipants,
    VoidCallback? onJarvis,
  }) {
    return MaterialApp(
      home: Scaffold(
        bottomNavigationBar: MeetingControlsBar(
          connected: connected,
          primaryActions: [
            MeetingControlAction(
              icon: Icons.mic,
              label: 'Mic',
              onPressed: onMic,
            ),
          ],
          secondaryActions: [
            MeetingControlAction(
              icon: Icons.people_outline,
              label: 'Participants',
              onPressed: onParticipants,
            ),
          ],
          onLeave: onLeave,
          onJarvis: onJarvis,
        ),
      ),
    );
  }

  testWidgets('Disconnected controls only expose leave', (tester) async {
    var leaves = 0;

    await tester.pumpWidget(
      page(
        connected: false,
        onLeave: () => leaves++,
        onMic: () {},
        onJarvis: () {},
      ),
    );

    expect(find.text('Mic'), findsNothing);
    expect(find.text('Jarvis'), findsNothing);
    expect(find.text('More'), findsNothing);

    await tester.tap(find.text('Leave'));
    expect(leaves, 1);
  });

  testWidgets('Connected microphone control invokes action', (tester) async {
    var taps = 0;

    await tester.pumpWidget(page(connected: true, onMic: () => taps++));

    await tester.tap(find.byTooltip('Mic'));

    expect(taps, 1);
    expect(find.text('Jarvis'), findsNothing);
  });

  testWidgets('Secondary actions remain accessible', (tester) async {
    var taps = 0;

    await tester.pumpWidget(
      page(connected: true, onParticipants: () => taps++),
    );

    await tester.tap(find.byTooltip('More'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Participants'));
    await tester.pumpAndSettle();

    expect(taps, 1);
  });

  testWidgets('Small mobile viewport has no layout overflow', (tester) async {
    await tester.binding.setSurfaceSize(const Size(320, 640));

    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      page(connected: true, onMic: () {}, onJarvis: () {}, onLeave: () {}),
    );

    expect(tester.takeException(), isNull);
  });
}
