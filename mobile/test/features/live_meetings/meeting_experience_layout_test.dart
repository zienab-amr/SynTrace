import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syntrace/features/live_meetings/presentation/widgets/lobby/meeting_lobby_layout.dart';
import 'package:syntrace/features/live_meetings/presentation/widgets/call/meeting_participant_grid.dart';

void main() {
  for (final size in [const Size(320, 640), const Size(1440, 900)]) {
    for (final brightness in Brightness.values) {
      testWidgets('Lobby action stays visible at $size in $brightness', (
        tester,
      ) async {
        await tester.binding.setSurfaceSize(size);
        addTearDown(() => tester.binding.setSurfaceSize(null));
        var joins = 0;
        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData(brightness: brightness),
            home: Scaffold(
              body: MeetingLobbyLayout(
                title: 'Planning',
                status: 'In progress',
                description: 'Before joining',
                preview: const SizedBox(height: 400),
                consent: const SizedBox(height: 350),
                primaryLabel: 'Join meeting',
                onPrimary: () => joins++,
              ),
            ),
          ),
        );
        await tester.tap(find.text('Join meeting'));
        expect(joins, 1);
        expect(tester.takeException(), isNull);
      });
    }
  }
  testWidgets('Busy lobby disables entry', (tester) async {
    var joins = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MeetingLobbyLayout(
            title: 'Planning',
            status: 'In progress',
            description: 'Before joining',
            primaryLabel: 'Join meeting',
            busy: true,
            onPrimary: () => joins++,
          ),
        ),
      ),
    );
    await tester.tap(find.text('Join meeting'));
    expect(joins, 0);
    expect(tester.takeException(), isNull);
  });
  testWidgets('Single participant fills the available call stage', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(390, 1000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MeetingParticipantGrid(
            itemCount: 1,
            itemBuilder: (_, _) =>
                const SizedBox.expand(key: ValueKey('stage')),
          ),
        ),
      ),
    );
    expect(
      tester.getSize(find.byKey(const ValueKey('stage'))).height,
      greaterThan(900),
    );
    expect(tester.takeException(), isNull);
  });
}
