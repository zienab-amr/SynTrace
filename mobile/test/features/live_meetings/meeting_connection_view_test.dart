import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syntrace/features/live_meetings/presentation/widgets/call/meeting_connection_view.dart';

void main() {
  Widget page(MeetingConnectionPhase phase, {VoidCallback? onReconnect}) {
    return MaterialApp(
      home: Scaffold(
        body: MeetingConnectionView(phase: phase, onReconnect: onReconnect),
      ),
    );
  }

  testWidgets('Disconnected state allows explicit reconnect', (tester) async {
    var retries = 0;

    await tester.pumpWidget(
      page(MeetingConnectionPhase.disconnected, onReconnect: () => retries++),
    );

    expect(find.text('Connection interrupted'), findsOneWidget);

    await tester.tap(find.text('Reconnect'));

    expect(retries, 1);
  });

  testWidgets('Restricted state cannot reconnect', (tester) async {
    await tester.pumpWidget(
      page(MeetingConnectionPhase.restricted, onReconnect: () {}),
    );

    expect(find.text('Meeting access unavailable'), findsOneWidget);

    expect(find.text('Reconnect'), findsNothing);
  });

  testWidgets('Reconnecting shows progress without duplicate action', (
    tester,
  ) async {
    await tester.pumpWidget(page(MeetingConnectionPhase.reconnecting));

    expect(find.byType(CircularProgressIndicator), findsOneWidget);

    expect(find.text('Reconnect'), findsNothing);
  });
}
