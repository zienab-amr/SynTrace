import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:livekit_client/livekit_client.dart' as lk;
import 'package:syntrace/features/live_meetings/presentation/controllers/meeting_screen_share_controller.dart';

class _FakeVideoTrack extends Fake implements lk.LocalVideoTrack {
  _FakeVideoTrack(this.id);
  final String id;
  bool stopped = false;

  @override
  Future<bool> stop() async {
    stopped = true;
    return true;
  }
}

class _FakePublication extends Fake
    implements lk.LocalTrackPublication<lk.LocalVideoTrack> {
  _FakePublication({required this.track});

  @override
  final lk.LocalVideoTrack track;

  @override
  lk.TrackSource get source => lk.TrackSource.screenShareVideo;

  @override
  bool get muted => false;
}

class _FakeLocalParticipant extends Fake implements lk.LocalParticipant {
  final List<_FakePublication> _pubs = [];
  int setScreenShareDisabledCalls = 0;
  int publishCalls = 0;
  Completer<void>? holdPublish;
  bool throwOnPublish = false;

  @override
  List<lk.LocalTrackPublication<lk.LocalVideoTrack>>
  get videoTrackPublications => List.unmodifiable(_pubs);

  @override
  Future<lk.LocalTrackPublication<lk.LocalVideoTrack>> publishVideoTrack(
    lk.LocalVideoTrack track, {
    lk.VideoPublishOptions? publishOptions,
  }) async {
    publishCalls++;
    final gate = holdPublish;
    if (gate != null) {
      holdPublish = null;
      await gate.future;
      if (throwOnPublish) {
        throwOnPublish = false;
        throw StateError('publish failed');
      }
    }
    final pub = _FakePublication(track: track);
    _pubs.add(pub);
    return pub;
  }

  @override
  Future<lk.LocalTrackPublication<lk.LocalVideoTrack>?> setScreenShareEnabled(
    bool enabled, {
    bool? captureScreenAudio = false,
    lk.ScreenShareCaptureOptions? screenShareCaptureOptions,
  }) async {
    if (!enabled) {
      setScreenShareDisabledCalls++;
      _pubs.clear();
    }
    return null;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'stale attempt cannot clear newer attempt display or Android service',
    () async {
      final track1 = _FakeVideoTrack('t1');
      final track2 = _FakeVideoTrack('t2');
      final stoppedIds = <String>[];
      var captureCount = 0;
      var bgEnabled = false;
      var enableCalls = 0;
      var disableCalls = 0;
      final verify1 = Completer<bool>();
      final participant = _FakeLocalParticipant();

      final controller = MeetingScreenShareController.forTesting(
        isAndroid: false,
        capture: () async => (++captureCount == 1) ? track1 : track2,
        stopTrack: (t) async => stoppedIds.add((t as _FakeVideoTrack).id),
      );

      final attempt1 = controller.start(
        participant,
        canContinue: () => true,
        verifyAccess: () => verify1.future,
      );
      await Future<void>.delayed(Duration.zero);

      // Attempt 2 starts while Attempt 1 is awaiting verifyAccess().
      final attempt2Ok = await controller.start(
        participant,
        canContinue: () => true,
        verifyAccess: () async => true,
      );
      expect(attempt2Ok, isTrue);
      expect(identical(controller.display, track2), isTrue);

      // Now Attempt 1 resumes and discovers it is stale.
      verify1.complete(true);
      final attempt1Ok = await attempt1;
      expect(attempt1Ok, isFalse);

      // Attempt 1 stopped ONLY its own track1 and MUST NOT disturb Attempt 2.
      expect(stoppedIds, ['t1']);
      expect(identical(controller.display, track2), isTrue);
      expect(bgEnabled, isFalse);
      expect(disableCalls, 0);
      expect(participant.setScreenShareDisabledCalls, 0);
      expect(enableCalls, 0);
    },
  );

  test('cancelCapture during delayed capture stops orphaned track', () async {
    final captureGate = Completer<lk.LocalVideoTrack>();
    final track1 = _FakeVideoTrack('delayed');
    final stoppedIds = <String>[];
    final participant = _FakeLocalParticipant();

    final controller = MeetingScreenShareController.forTesting(
      capture: () => captureGate.future,
      stopTrack: (t) async => stoppedIds.add((t as _FakeVideoTrack).id),
    );

    final startFuture = controller.start(
      participant,
      canContinue: () => true,
      verifyAccess: () async => true,
    );
    await Future<void>.delayed(Duration.zero);
    await controller.cancelCapture();

    captureGate.complete(track1);
    expect(await startFuture, isFalse);
    expect(controller.display, isNull);
    expect(stoppedIds, ['delayed']);
  });

  test('start, stop, and restart succeeds with clean ownership', () async {
    final tracks = [_FakeVideoTrack('r1'), _FakeVideoTrack('r2')];
    var idx = 0;
    final stoppedIds = <String>[];
    final participant = _FakeLocalParticipant();

    final controller = MeetingScreenShareController.forTesting(
      capture: () async => tracks[idx++],
      stopTrack: (t) async => stoppedIds.add((t as _FakeVideoTrack).id),
    );

    expect(
      await controller.start(
        participant,
        canContinue: () => true,
        verifyAccess: () async => true,
      ),
      isTrue,
    );
    await controller.stop(participant);
    expect(controller.display, isNull);
    expect(stoppedIds, ['r1']);

    expect(
      await controller.start(
        participant,
        canContinue: () => true,
        verifyAccess: () async => true,
      ),
      isTrue,
    );
    expect(identical(controller.display, tracks[1]), isTrue);
  });

  test(
    'permission revocation during verifyAccess releases owned track and service',
    () async {
      final track1 = _FakeVideoTrack('revoked');
      final stoppedIds = <String>[];
      var allowed = true;
      var bgEnabled = false;
      var disableCalls = 0;
      final participant = _FakeLocalParticipant();

      final controller = MeetingScreenShareController.forTesting(
        isAndroid: true,
        capture: () async => track1,
        stopTrack: (t) async => stoppedIds.add((t as _FakeVideoTrack).id),
        isBackgroundEnabled: () => bgEnabled,
        enableBackground: () async {
          bgEnabled = true;
          return true;
        },
        disableBackground: () async {
          disableCalls++;
          bgEnabled = false;
        },
      );

      final ok = await controller.start(
        participant,
        canContinue: () => allowed,
        verifyAccess: () async {
          allowed = false;
          return false;
        },
      );
      expect(ok, isFalse);
      expect(controller.display, isNull);
      expect(controller.ownsService, isFalse);
      expect(stoppedIds, ['revoked']);
      expect(disableCalls, 1);
    },
  );

  test(
    'stale attempt failing publish does not stop newer attempt session',
    () async {
      final track1 = _FakeVideoTrack('p1');
      final track2 = _FakeVideoTrack('p2');
      var count = 0;
      final stoppedIds = <String>[];
      final hold1 = Completer<void>();
      final participant = _FakeLocalParticipant()
        ..holdPublish = hold1
        ..throwOnPublish = true;

      final controller = MeetingScreenShareController.forTesting(
        capture: () async => (++count == 1) ? track1 : track2,
        stopTrack: (t) async => stoppedIds.add((t as _FakeVideoTrack).id),
      );

      final attempt1 = controller.start(
        participant,
        canContinue: () => true,
        verifyAccess: () async => true,
      );
      await Future<void>.delayed(Duration.zero);

      final attempt2Ok = await controller.start(
        participant,
        canContinue: () => true,
        verifyAccess: () async => true,
      );
      expect(attempt2Ok, isTrue);

      hold1.complete();
      await expectLater(attempt1, throwsStateError);
      expect(stoppedIds, ['p1']);
      expect(identical(controller.display, track2), isTrue);
      expect(participant.setScreenShareDisabledCalls, 0);
    },
  );

  test(
    'close() during capture stops track and blocks subsequent starts',
    () async {
      final captureGate = Completer<lk.LocalVideoTrack>();
      final track1 = _FakeVideoTrack('closed');
      final stoppedIds = <String>[];
      final participant = _FakeLocalParticipant();

      final controller = MeetingScreenShareController.forTesting(
        capture: () => captureGate.future,
        stopTrack: (t) async => stoppedIds.add((t as _FakeVideoTrack).id),
      );

      final startFuture = controller.start(
        participant,
        canContinue: () => true,
        verifyAccess: () async => true,
      );
      await Future<void>.delayed(Duration.zero);
      await controller.close();
      captureGate.complete(track1);

      expect(await startFuture, isFalse);
      expect(stoppedIds, ['closed']);
      expect(
        await controller.start(
          participant,
          canContinue: () => true,
          verifyAccess: () async => true,
        ),
        isFalse,
      );
    },
  );

  test(
    'enableBackground completing after cancel disables without claiming ownership',
    () async {
      final enableGate = Completer<bool>();
      var disableCalls = 0;
      final participant = _FakeLocalParticipant();

      final controller = MeetingScreenShareController.forTesting(
        isAndroid: true,
        capture: () async => _FakeVideoTrack('never'),
        enableBackground: () => enableGate.future,
        disableBackground: () async => disableCalls++,
      );

      final startFuture = controller.start(
        participant,
        canContinue: () => true,
        verifyAccess: () async => true,
      );
      await Future<void>.delayed(Duration.zero);
      await controller.cancelCapture();
      enableGate.complete(true);

      expect(await startFuture, isFalse);
      expect(controller.ownsService, isFalse);
      expect(disableCalls, 1);
    },
  );

  test('a pending stop cannot disable a newer screen share', () async {
    final participant = _FakeLocalParticipant();
    final stopped = Completer<void>();
    final tracks = [_FakeVideoTrack('old'), _FakeVideoTrack('new')];
    var captures = 0;
    final controller = MeetingScreenShareController.forTesting(
      capture: () async => tracks[captures++],
      stopTrack: (_) => stopped.future,
    );
    Future<bool> start() => controller.start(
      participant,
      canContinue: () => true,
      verifyAccess: () async => true,
    );
    expect(await start(), isTrue);
    final stopping = controller.stop(participant);
    expect(identical(stopping, controller.stop(participant)), isTrue);
    expect(await start(), isFalse);
    expect(captures, 1);
    stopped.complete();
    await stopping;
    expect(await start(), isTrue);
    expect(identical(controller.display, tracks[1]), isTrue);
    expect(participant.setScreenShareDisabledCalls, 1);
    await controller.stop(participant);
  });
}
