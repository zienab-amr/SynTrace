import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syntrace/features/live_meetings/presentation/widgets/call/meeting_controls_bar.dart';

void main() {
  Widget page({
    bool connected = true,
    bool closing = false,
    VoidCallback? mic,
    VoidCallback? participants,
    VoidCallback? leave,
    VoidCallback? jarvis,
    bool full = false,
  }) {
    return MaterialApp(
      home: Scaffold(
        bottomNavigationBar: MeetingControlsBar(
          connected: connected,
          closing: closing,
          onLeave: leave,
          onJarvis: jarvis,
          primaryActions: [
            MeetingControlAction(icon: Icons.mic, label: 'Mic', onPressed: mic),
            if (full) ...[
              MeetingControlAction(
                icon: Icons.videocam,
                label: 'Camera',
                onPressed: mic,
              ),
              MeetingControlAction(
                icon: Icons.screen_share,
                label: 'Share',
                onPressed: mic,
              ),
            ],
          ],
          secondaryActions: [
            MeetingControlAction(
              icon: Icons.people,
              label: 'Participants',
              onPressed: participants,
            ),
          ],
        ),
      ),
    );
  }

  testWidgets('Closing disables all primary tools and leave', (tester) async {
    var calls = 0;
    await tester.pumpWidget(
      page(
        closing: true,
        mic: () => calls++,
        leave: () => calls++,
        jarvis: () => calls++,
      ),
    );
    expect(
      tester
          .widget<IconButton>(find.widgetWithIcon(IconButton, Icons.mic))
          .onPressed,
      isNull,
    );
    expect(
      tester
          .widget<IconButton>(
            find.widgetWithIcon(IconButton, Icons.more_horiz_rounded),
          )
          .onPressed,
      isNull,
    );
    expect(find.text('Leaving...'), findsOneWidget);
    expect(calls, 0);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('Four primary controls fit a narrow viewport', (tester) async {
    await tester.binding.setSurfaceSize(const Size(320, 640));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      page(
        full: true,
        mic: () {},
        participants: () {},
        jarvis: () {},
        leave: () {},
      ),
    );
    expect(find.byTooltip('Mic'), findsOneWidget);
    expect(find.byTooltip('Share'), findsOneWidget);
    expect(find.text('Leave'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('More selection is ignored after connection is lost', (
    tester,
  ) async {
    var calls = 0;
    var connected = true;
    late StateSetter update;
    await tester.pumpWidget(
      MaterialApp(
        home: StatefulBuilder(
          builder: (context, setState) {
            update = setState;
            return Scaffold(
              bottomNavigationBar: MeetingControlsBar(
                connected: connected,
                primaryActions: const [],
                secondaryActions: [
                  MeetingControlAction(
                    icon: Icons.people,
                    label: 'Participants',
                    onPressed: () => calls++,
                  ),
                ],
                onLeave: () {},
              ),
            );
          },
        ),
      ),
    );
    await tester.tap(find.byTooltip('More'));
    await tester.pumpAndSettle();
    update(() => connected = false);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Participants'));
    await tester.pumpAndSettle();
    expect(calls, 0);
    expect(find.text('Leave'), findsOneWidget);
  });
}
