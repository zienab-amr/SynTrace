import 'package:syntrace/features/live_meetings/presentation/controllers/meeting_access_controller.dart';

import 'dart:async';
import 'dart:collection';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:livekit_client/livekit_client.dart' as lk;
import 'package:mocktail/mocktail.dart';
import 'package:syntrace/features/live_meetings/data/models/live_meeting_room.dart';
import 'package:syntrace/features/live_meetings/data/models/live_meeting_credentials.dart';
import 'package:syntrace/features/live_meetings/data/models/live_meeting_capabilities.dart';
import 'package:syntrace/features/live_meetings/data/repositories/live_meeting_repository.dart';
import 'package:syntrace/features/live_meetings/presentation/cubit/meeting_intelligence_controller.dart';
import 'package:syntrace/features/live_meetings/presentation/screens/live_meeting_call_screen.dart';

class _Room extends Mock implements lk.Room {}

class _Access extends Fake implements MeetingAccessController {
  final _Api next = _Api();
  int checks = 0;
  @override
  bool get sameSession => true;
  @override
  bool get canReadMeetings => true;
  @override
  Future<LiveMeetingRepository?> recover() async =>
      ++checks == 1 ? next : _Api();
}

class _Api extends Fake implements LiveMeetingRepository {
  int leaves = 0;
  bool failLeave = false;
  Completer<void>? leavePending;
  int joins = 0;
  bool? requestedConsent = true;
  bool allowJoin = true;
  @override
  Future<LiveMeetingCredentials> join(
    String id, {
    required bool? transcriptionConsent,
  }) async {
    joins++;
    requestedConsent = transcriptionConsent;
    return LiveMeetingCredentials(
      meetingId: id,
      participantId: 'person',
      participantIdentity: 'person',
      displayName: 'Test',
      isHost: false,
      transcriptionConsent: false,
      serverUrl: 'wss://example.invalid',
      participantToken: 'renewed',
      expiresAt: DateTime.now().add(const Duration(minutes: 5)),
    );
  }

  bool current = true;
  bool ended = false;
  Completer<LiveMeetingRoom>? pendingRead;
  int reads = 0;
  @override
  bool get isCurrent => current;
  @override
  void dispose() {}
  @override
  Future<void> leave(String id) async {
    leaves++;
    if (failLeave) throw const LiveMeetingException('Leave not confirmed');
    await leavePending?.future;
  }

  @override
  Future<LiveMeetingRoom> get(String id) async {
    reads++;
    return pendingRead == null ? meeting : await pendingRead!.future;
  }

  LiveMeetingRoom get meeting => LiveMeetingRoom(
    id: 'room',
    projectId: 'project',
    title: 'Planning a release with the entire team',
    hostEmployeeId: 'owner',
    isHost: false,
    createdAtUtc: DateTime.utc(2026),
    startedAtUtc: DateTime.now().toUtc().subtract(const Duration(hours: 1)),
    status: ended ? LiveMeetingStatus.ended : LiveMeetingStatus.active,
    processingStatus: MeetingProcessingStatus.notStarted,
  );
  @override
  Future<LiveMeetingCapabilities> capabilities(String id) async =>
      LiveMeetingCapabilities(
        isHost: false,
        canJoin: allowJoin,
        canManageParticipants: false,
        canManageInvitations: false,
        canUseCopilot: false,
        canReadTranscript: false,
      );
}

void main() {
  for (final size in const [
    Size(320, 568),
    Size(390, 844),
    Size(391, 844),
    Size(667, 320),
    Size(768, 1024),
    Size(1440, 900),
  ]) {
    testWidgets('one room survives minimize, navigation and restore at $size', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final room = _Room();
      final events = lk.EventsEmitter<lk.RoomEvent>();
      final api = _Api();
      final access = _Access();
      final staleRead = size.width == 391;
      final recover = size.width == 390 || staleRead;
      final denied = size.width == 1440;
      access.next.allowJoin = !denied;
      when(
        () => room.createListener(),
      ).thenAnswer((_) => lk.EventsListener<lk.RoomEvent>(events));
      when(() => room.localParticipant).thenReturn(null);
      when(
        () => room.remoteParticipants,
      ).thenReturn(UnmodifiableMapView(<String, lk.RemoteParticipant>{}));
      when(
        () => room.connect(
          any(),
          any(),
          connectOptions: any(named: 'connectOptions'),
        ),
      ).thenAnswer((_) async {});
      when(() => room.disconnect()).thenAnswer((_) async {});
      when(() => room.dispose()).thenAnswer((_) async => true);
      final key = GlobalKey<MeetingSessionHostState>();
      final nav = GlobalKey<NavigatorState>();
      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: nav,
          builder: (_, child) => MeetingSessionHost(key: key, child: child!),
          home: const Scaffold(body: Text('Workspace')),
        ),
      );
      final host = key.currentState!;
      expect(host.reserve(), isTrue);
      expect(host.reserve(), isFalse);
      final session = MeetingSession(
        meeting: api.meeting,
        credentials: LiveMeetingCredentials(
          meetingId: 'room',
          participantId: 'person',
          participantIdentity: 'person',
          displayName: 'Test',
          isHost: false,
          transcriptionConsent: false,
          serverUrl: 'wss://example.invalid',
          participantToken: 'synthetic',
          expiresAt: DateTime.now().add(const Duration(minutes: 5)),
        ),
        initialCamera: false,
        initialMicrophone: false,
        room: room,
        access: recover || denied ? access : null,
        repository: api,
        intelligence: MeetingIntelligenceController(
          meetingId: 'room',
          repository: api,
        ),
      );
      unawaited(host.begin(nav.currentState!, session));
      await tester.pumpAndSettle();
      expect(find.text('Connected'), findsOneWidget);
      await tester.tap(find.byTooltip('Minimize meeting'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('Return to meeting'), findsOneWidget);
      expect(host.reserve(), isFalse);
      unawaited(
        nav.currentState!.pushReplacement<void, void>(
          MaterialPageRoute(
            builder: (_) => const Scaffold(body: Text('Other screen')),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Other screen'), findsOneWidget);
      expect(find.byTooltip('Unmute microphone'), findsOneWidget);
      events.streamCtrl.add(const lk.RoomReconnectingEvent());
      await tester.pump();
      await tester.pump();
      expect(find.textContaining('reconnecting'), findsOneWidget);
      events.streamCtrl.add(const lk.RoomReconnectedEvent());
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Return to meeting'));
      await tester.pumpAndSettle();
      expect(find.text('Connected'), findsOneWidget);
      verify(
        () => room.connect(
          any(),
          any(),
          connectOptions: any(named: 'connectOptions'),
        ),
      ).called(1);
      verifyNever(() => room.disconnect());
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byTooltip('Leave meeting'), findsOneWidget);
      if (recover || denied) {
        if (staleRead) {
          api.pendingRead = Completer<LiveMeetingRoom>();
          await tester.pump(const Duration(seconds: 16));
          await tester.pump();
        }
        api.current = false;
        session.didChangeAppLifecycleState(AppLifecycleState.resumed);
        session.didChangeAppLifecycleState(AppLifecycleState.resumed);
        await tester.pumpAndSettle();
        expect(access.next.joins, recover ? 1 : 0);
        if (recover) {
          expect(access.next.requestedConsent, isNull);
          verify(
            () => room.connect(
              any(),
              'renewed',
              connectOptions: any(named: 'connectOptions'),
            ),
          ).called(1);
          if (staleRead) {
            api.pendingRead!.complete(api.meeting);
            await tester.pumpAndSettle();
            expect(find.byTooltip('Unmute microphone'), findsOneWidget);
          }
          expect(find.byTooltip('Unmute microphone'), findsOneWidget);
          await tester.tap(find.byTooltip('Leave meeting'));
        }
      } else if (size.width == 320) {
        api.ended = true;
        await tester.pump(const Duration(seconds: 16));
      } else if (size.width == 768) {
        api.current = false;
        session.didChangeAppLifecycleState(AppLifecycleState.resumed);
      } else {
        await tester.tap(find.byTooltip('Leave meeting'));
      }
      await tester.pumpAndSettle();
      expect(find.text('Other screen'), findsOneWidget);
      expect(find.byTooltip('Return to meeting'), findsNothing);
      expect(api.leaves, api.ended || !api.current ? 0 : 1);
      expect(access.next.leaves, recover ? 1 : 0);
      verify(() => room.disconnect()).called(recover ? 2 : 1);
      verify(() => room.dispose()).called(1);
      expect(host.reserve(), isTrue);
      await events.dispose();
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }
  for (final mode in ['leave', 'end', 'failed leave', 'lost acknowledgement']) {
    testWidgets('hung room teardown: $mode', (tester) async {
      final room = _Room();
      final events = lk.EventsEmitter<lk.RoomEvent>();
      final api = _Api();
      final hung = Completer<void>();
      when(
        () => room.createListener(),
      ).thenAnswer((_) => lk.EventsListener<lk.RoomEvent>(events));
      when(() => room.localParticipant).thenReturn(null);
      when(
        () => room.remoteParticipants,
      ).thenReturn(UnmodifiableMapView(<String, lk.RemoteParticipant>{}));
      when(
        () => room.connect(
          any(),
          any(),
          connectOptions: any(named: 'connectOptions'),
        ),
      ).thenAnswer((_) async {});
      when(() => room.disconnect()).thenAnswer((_) => hung.future);
      when(() => room.dispose()).thenAnswer((_) async => true);
      final key = GlobalKey<MeetingSessionHostState>();
      final nav = GlobalKey<NavigatorState>();
      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: nav,
          builder: (_, child) => MeetingSessionHost(key: key, child: child!),
          home: const Scaffold(body: Text('Workspace')),
        ),
      );
      final host = key.currentState!;
      expect(host.reserve(), isTrue);
      final session = MeetingSession(
        meeting: api.meeting,
        credentials: LiveMeetingCredentials(
          meetingId: 'room',
          participantId: 'person',
          participantIdentity: 'person',
          displayName: 'Test',
          isHost: false,
          transcriptionConsent: false,
          serverUrl: 'wss://example.invalid',
          participantToken: 'synthetic',
          expiresAt: DateTime.now().add(const Duration(minutes: 5)),
        ),
        initialCamera: false,
        initialMicrophone: false,
        room: room,
        repository: api,
        intelligence: MeetingIntelligenceController(
          meetingId: 'room',
          repository: api,
        ),
      );
      unawaited(host.begin(nav.currentState!, session));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Minimize meeting'));
      await tester.pumpAndSettle();
      if (mode == 'end') {
        api.ended = true;
        await tester.pump(const Duration(seconds: 16));
      } else {
        api.failLeave = mode == 'failed leave';
        if (mode == 'lost acknowledgement') {
          api.leavePending = Completer<void>();
        }
        await tester.tap(find.byTooltip('Leave meeting'));
        await tester.pump();
      }
      await tester.pump(const Duration(seconds: 13));
      await tester.pump();
      if (mode == 'failed leave' || mode == 'lost acknowledgement') {
        if (mode == 'lost acknowledgement') {
          await tester.pump(const Duration(seconds: 6));
        }
        await tester.pumpAndSettle();
        expect(api.leaves, 1);
        expect(host.reserve(), isFalse);
        expect(find.byTooltip('Leave meeting'), findsOneWidget);
        api.failLeave = false;
        await tester.tap(find.byTooltip('Leave meeting'));
        await tester.pump();
        await tester.pump(const Duration(seconds: 13));
        await tester.pump();
        if (mode == 'lost acknowledgement') {
          expect(api.leaves, 1);
          api.leavePending!.complete();
        }
      }
      await tester.pumpAndSettle();
      expect(find.text('Workspace'), findsOneWidget);
      expect(find.byTooltip('Return to meeting'), findsNothing);
      expect(host.reserve(), isTrue);
      expect(
        api.leaves,
        mode == 'end'
            ? 0
            : mode == 'failed leave'
            ? 2
            : 1,
      );
      expect(api.joins, 0);
      verify(() => room.disconnect()).called(1);
      // Retire the engine even when the original disconnect never settles.
      // Its callbacks belong exclusively to the old room.
      if (mode == 'leave') {
        await tester.pump(const Duration(seconds: 13));
        await tester.pumpAndSettle();
        verify(() => room.dispose()).called(1);
      }
      hung.complete();
      await tester.pumpAndSettle();
      if (mode != 'leave') {
        verify(() => room.dispose()).called(1);
      }
      await events.dispose();
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }
}
