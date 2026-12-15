import 'package:flutter/foundation.dart';
import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:livekit_client/livekit_client.dart' as lk;
import 'package:mocktail/mocktail.dart';
import 'package:syntrace/features/live_meetings/data/models/live_meeting_room.dart';
import 'package:syntrace/features/live_meetings/presentation/controllers/meeting_screen_share_controller.dart';
import 'package:syntrace/features/live_meetings/presentation/widgets/call/live_participant_tile.dart';

class _Video extends Mock implements lk.LocalVideoTrack {}

class _Local extends Mock implements lk.LocalParticipant {}

class _Publication extends Mock
    implements lk.LocalTrackPublication<lk.LocalVideoTrack> {}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _Video track;
  late _Local local;
  late _Publication pub;
  setUp(() {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    track = _Video();
    local = _Local();
    pub = _Publication();
    when(() => track.stop()).thenAnswer((_) async => true);
    when(
      () => local.setScreenShareEnabled(false),
    ).thenAnswer((_) async => null);
    when(() => local.publishVideoTrack(track)).thenAnswer((_) async => pub);
    when(() => local.videoTrackPublications).thenReturn([pub]);
    when(() => pub.source).thenReturn(lk.TrackSource.screenShareVideo);
    when(() => pub.muted).thenReturn(false);
    when(() => pub.track).thenReturn(track);
  });
  test('No display publication until server access is verified', () async {
    final controller = MeetingScreenShareController.withCapture(
      () async => track,
    );
    expect(
      await controller.start(
        local,
        canContinue: () => true,
        verifyAccess: () async => false,
      ),
      isFalse,
    );
    verifyNever(() => local.publishVideoTrack(track));
    verify(() => track.stop()).called(1);
    expect(controller.display, isNull);
  });
  test(
    'Late picker completion after leave stops the unowned capture',
    () async {
      final picker = Completer<lk.LocalVideoTrack>();
      final controller = MeetingScreenShareController.withCapture(
        () => picker.future,
      );
      final result = controller.start(
        local,
        canContinue: () => true,
        verifyAccess: () async => true,
      );
      await controller.close();
      picker.complete(track);
      expect(await result, isFalse);
      verify(() => track.stop()).called(1);
      verifyNever(() => local.publishVideoTrack(track));
    },
  );
  test(
    'Revocation during server check releases display before verification returns',
    () async {
      final waiting = Completer<void>();
      final response = Completer<bool>();
      final controller = MeetingScreenShareController.withCapture(
        () async => track,
      );
      final result = controller.start(
        local,
        canContinue: () => true,
        verifyAccess: () {
          waiting.complete();
          return response.future;
        },
      );
      await waiting.future;
      await controller.cancelCapture();
      verify(() => track.stop()).called(1);
      response.complete(true);
      expect(await result, isFalse);
      verifyNever(() => local.publishVideoTrack(track));
    },
  );
  test(
    'Publication failure stops display even without a published track',
    () async {
      when(
        () => local.publishVideoTrack(track),
      ).thenThrow(StateError('publish'));
      final controller = MeetingScreenShareController.withCapture(
        () async => track,
      );
      await expectLater(
        controller.start(
          local,
          canContinue: () => true,
          verifyAccess: () async => true,
        ),
        throwsStateError,
      );
      verify(() => track.stop()).called(1);
    },
  );
  test('Stage focus follows live unmuted display publications only', () async {
    final controller = MeetingScreenShareController.withCapture(
      () async => track,
    );
    expect(
      await controller.start(
        local,
        canContinue: () => true,
        verifyAccess: () async => true,
      ),
      isTrue,
    );
    expect(LiveParticipantTile.hasScreenShare(local), isTrue);
    when(() => pub.muted).thenReturn(true);
    expect(LiveParticipantTile.hasScreenShare(local), isFalse);
    when(() => pub.muted).thenReturn(false);
    when(() => pub.track).thenReturn(null);
    expect(LiveParticipantTile.hasScreenShare(local), isFalse);
    await controller.close();
    verify(() => track.stop()).called(1);
  });
  test(
    'Offset-less SQL room times and offset-aware times are the same instant',
    () {
      expect(meetingDate('2026-12-15T15:00:00')!.isUtc, isTrue);
      expect(
        meetingDate('2026-12-15T15:00:00'),
        meetingDate('2026-12-15T17:00:00+02:00'),
      );
    },
  );
}
