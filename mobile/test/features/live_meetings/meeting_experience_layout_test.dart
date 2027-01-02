import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:mocktail/mocktail.dart';
import 'package:syntrace/features/live_meetings/data/models/live_meeting_capabilities.dart';
import 'package:syntrace/features/live_meetings/data/models/meeting_guest_link.dart';
import 'package:syntrace/features/live_meetings/data/repositories/live_meeting_repository.dart';
import 'package:syntrace/features/live_meetings/presentation/widgets/invitations/meeting_invitations_panel.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syntrace/features/live_meetings/presentation/widgets/lobby/meeting_lobby_layout.dart';
import 'package:syntrace/features/live_meetings/presentation/widgets/call/meeting_participant_grid.dart';

import 'package:syntrace/features/live_meetings/presentation/widgets/call/meeting_controls_bar.dart';
import 'package:syntrace/features/settings/presentation/widgets/tabs/appearance_tab.dart';

class _InvitationApi extends Mock implements LiveMeetingRepository {}

void main() {
  testWidgets('Guest link requires configuration and renewed host authority', (
    tester,
  ) async {
    const origin = String.fromEnvironment('PUBLIC_REACT_URL');
    final base = MeetingGuestLink.parseOrigin(origin);
    final api = _InvitationApi();
    final token = 'a' * 64;
    var allowed = true;
    when(() => api.isCurrent).thenReturn(true);
    when(() => api.capabilities('meeting')).thenAnswer(
      (_) async => LiveMeetingCapabilities(
        isHost: true,
        canJoin: true,
        canManageParticipants: false,
        canManageInvitations: allowed,
        canUseCopilot: false,
        canReadTranscript: false,
      ),
    );
    when(
      () => api.invitations('meeting', page: 1),
    ).thenAnswer((_) async => {'items': [], 'totalCount': 0});
    when(
      () => api.createInvitation('meeting', expiresInMinutes: 60, maxUses: 1),
    ).thenAnswer((_) async => {'invitationToken': token});
    const channel = MethodChannel('dev.fluttercommunity.plus/share');
    final messenger = tester.binding.defaultBinaryMessenger;
    final copies = <String>[];
    final shares = <String>[];
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        copies.add(call.arguments['text'] as String);
      }
      return null;
    });
    messenger.setMockMethodCallHandler(channel, (call) async {
      shares.add(call.arguments['text'] as String);
      return 'success';
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(SystemChannels.platform, null);
      messenger.setMockMethodCallHandler(channel, null);
    });
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MeetingInvitationsPanel(meetingId: 'meeting', repository: api),
        ),
      ),
    );
    await tester.pumpAndSettle();
    Future<void> tap(String label) async {
      final button = find.text(label);
      await tester.ensureVisible(button);
      await tester.pumpAndSettle();
      await tester.tap(button);
      await tester.pumpAndSettle();
    }

    await tap('Generate invitation');
    if (base == null) {
      verifyNever(
        () => api.createInvitation('meeting', expiresInMinutes: 60, maxUses: 1),
      );
      expect(find.text('Copy guest link'), findsNothing);
      return;
    }
    await tap('Share guest link');
    await tap('Copy guest link');
    expect(copies, [MeetingGuestLink.build(base, token)]);
    expect(shares, copies);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    allowed = false;
    await tap('Copy guest link');
    expect(copies, hasLength(1));
    expect(find.text('Share guest link'), findsNothing);
  });

  for (final width in [360.0, 768.0, 1024.0, 1440.0]) {
    for (final light in Brightness.values) {
      testWidgets(
        'Focused share, reachable actions and appearance $width $light',
        (tester) async {
          await tester.binding.setSurfaceSize(Size(width, 800));
          addTearDown(() => tester.binding.setSurfaceSize(null));
          var leave = 0;
          Widget app(Widget body) => MaterialApp(
            theme: ThemeData(brightness: light),
            home: MediaQuery(
              data: MediaQueryData(
                size: Size(width, 800),
                textScaler: const TextScaler.linear(1.25),
              ),
              child: body,
            ),
          );
          await tester.pumpWidget(
            app(
              Scaffold(
                body: MeetingParticipantGrid(
                  itemCount: 3,
                  focusedIndex: 1,
                  itemBuilder: (_, i) => SizedBox.expand(key: ValueKey(i)),
                ),
                bottomNavigationBar: MeetingControlsBar(
                  connected: true,
                  primaryActions: [
                    for (final label in ['Mic', 'Camera', 'Stop share'])
                      MeetingControlAction(
                        icon: Icons.mic,
                        label: label,
                        onPressed: () {},
                      ),
                  ],
                  secondaryActions: [
                    MeetingControlAction(
                      icon: Icons.people,
                      label: 'Participants',
                      onPressed: () {},
                    ),
                  ],
                  onJarvis: () {},
                  onLeave: () => leave++,
                ),
              ),
            ),
          );
          final screen = tester.getSize(find.byKey(const ValueKey(1)));
          final tile = tester.getSize(find.byKey(const ValueKey(0)));
          expect(
            screen.width * screen.height,
            greaterThan(tile.width * tile.height),
          );
          expect(find.byTooltip('Stop share').hitTestable(), findsOneWidget);
          await tester.tap(find.text('Leave'));
          expect(leave, 1);
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(app(const Scaffold(body: AppearanceTab())));
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
        },
      );
    }
  }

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
