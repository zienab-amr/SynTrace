import 'package:flutter_test/flutter_test.dart';
import 'package:syntrace/features/live_meetings/data/models/live_meeting_capabilities.dart';
import 'package:syntrace/features/live_meetings/data/repositories/live_meeting_repository.dart';
import 'package:syntrace/features/live_meetings/presentation/cubit/meeting_intelligence_controller.dart';

class _Rooms extends Fake implements LiveMeetingRepository {
  bool fail = false;
  int reads = 0;
  String scope = 'first';
  String operation = 'abababab-1234-1234-1234-123456789abc';

  @override
  bool get isCurrent => true;

  @override
  void dispose() {}

  @override
  Future<LiveMeetingCapabilities> capabilities(String id) async {
    if (fail) throw const FormatException();
    return const LiveMeetingCapabilities(
      isHost: true,
      canJoin: true,
      canManageParticipants: false,
      canManageInvitations: false,
      canUseCopilot: true,
      canReadTranscript: false,
    );
  }

  @override
  Future<Map> copilot(String id) async => {
    'meetingId': id,
    'evidenceScopeId': scope,
    'isBusy': false,
    'transcriptSequence': 1,
    'analyzedSequence': 1,
    'suggestions': [],
    'recoveredAnswerOperationId': operation,
  };

  @override
  Future<Map> recoveredAnswer(String id, String operationId) async {
    reads++;
    return {
      'answer': {'text': 'Recovered $reads'},
    };
  }
}

void main() {
  test('source access changes discard a recovered answer', () async {
    final rooms = _Rooms();
    final controller = MeetingIntelligenceController(
      meetingId: 'room',
      repository: rooms,
    );
    addTearDown(controller.dispose);
    await controller.refresh();
    expect(controller.answer?['text'], 'Recovered 1');
    rooms.scope = 'second';
    await controller.refresh();
    expect(controller.answer, isNull);
    expect(rooms.reads, 1);
  });

  test(
    'a refresh failure clears protected content without replaying an old answer',
    () async {
      final rooms = _Rooms();
      final controller = MeetingIntelligenceController(
        meetingId: 'room',
        repository: rooms,
      );
      addTearDown(controller.dispose);
      await controller.refresh();
      expect(controller.answer?['text'], 'Recovered 1');
      await controller.refresh();
      expect(rooms.reads, 1);
      rooms.fail = true;
      await controller.refresh();
      expect(controller.answer, isNull);
      rooms.fail = false;
      await controller.refresh();
      expect(rooms.reads, 1);
      expect(controller.answer, isNull);
      rooms.operation = 'abababab-1234-1234-1234-123456789abd';
      await controller.refresh();
      expect(controller.answer?['text'], 'Recovered 2');
    },
  );
}
