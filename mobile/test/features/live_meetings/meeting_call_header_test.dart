import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syntrace/features/live_meetings/presentation/widgets/call/meeting_call_header.dart';
import 'package:syntrace/features/live_meetings/presentation/widgets/call/meeting_connection_view.dart';

void main() {
  Widget page(MeetingConnectionPhase phase) {
    return MaterialApp(
      home: Scaffold(
        appBar: AppBar(
          title: MeetingCallHeader(
            title: 'Planning',
            phase: phase,
            connectedDuration: Stopwatch(),
            startedAt: DateTime.utc(2026, 1, 1),
          ),
        ),
      ),
    );
  }

  testWidgets('Uses connected duration instead of room creation time', (
    tester,
  ) async {
    await tester.pumpWidget(page(MeetingConnectionPhase.connected));

    expect(find.text('Connected time'), findsOneWidget);
    expect(find.text('00:00:00'), findsOneWidget);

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
