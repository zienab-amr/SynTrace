import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syntrace/features/live_meetings/presentation/widgets/call/meeting_call_header.dart';
import 'package:syntrace/features/live_meetings/presentation/widgets/call/meeting_connection_view.dart';

void main() {
  Widget page(MeetingConnectionPhase phase, {bool serverTime = true}) {
    return MaterialApp(
      home: Scaffold(
        appBar: AppBar(
          title: MeetingCallHeader(
            title: 'Planning',
            phase: phase,
            connectedDuration: Stopwatch(),
            startedAt: serverTime ? DateTime.utc(2026, 1, 1) : null,
            endedAt: serverTime ? DateTime.utc(2026, 1, 1, 1, 12, 39) : null,
          ),
        ),
      ),
    );
  }

  testWidgets('Uses connected duration instead of room creation time', (
    tester,
  ) async {
    await tester.pumpWidget(
      page(MeetingConnectionPhase.connected, serverTime: false),
    );

    expect(find.text('Connected time'), findsOneWidget);
    expect(find.text('00:00:00'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'Authoritative room time includes the interval before this client joined',
    (tester) async {
      await tester.pumpWidget(page(MeetingConnectionPhase.connected));
      expect(find.text('Room duration'), findsOneWidget);
      expect(find.text('01:12:39'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('Timer fits and remains aligned on a narrow screen', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(320, 640));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(page(MeetingConnectionPhase.connected));
    final label = tester.getRect(find.text('Room duration'));
    final digits = tester.getRect(find.text('01:12:39'));
    expect(label.right, closeTo(digits.right, 1));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('Hides timer when disconnected', (tester) async {
    await tester.pumpWidget(page(MeetingConnectionPhase.disconnected));

    expect(find.text('Connected time'), findsNothing);
    expect(find.text('Disconnected'), findsOneWidget);
  });

  testWidgets('Hides timer when access is restricted', (tester) async {
    await tester.pumpWidget(page(MeetingConnectionPhase.restricted));

    expect(find.text('Connected time'), findsNothing);
    expect(find.text('Access unavailable'), findsOneWidget);
  });
}
