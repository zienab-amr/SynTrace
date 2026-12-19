import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syntrace/features/live_meetings/data/models/live_meeting_capabilities.dart';
import 'package:syntrace/features/live_meetings/data/repositories/live_meeting_repository.dart';
import 'package:syntrace/features/live_meetings/presentation/cubit/meeting_intelligence_controller.dart';
import 'package:syntrace/features/live_meetings/presentation/widgets/copilot/meeting_intelligence_panel.dart';

class _FakeMeetingRepo extends Fake implements LiveMeetingRepository {
  Completer<Map<String, dynamic>>? holdAsk;
  Completer<LiveMeetingCapabilities>? holdCapabilities;
  int askCalls = 0;
  bool failNextAsk = false;

  @override
  bool get isCurrent => true;

  @override
  void dispose() {}

  @override
  Future<LiveMeetingCapabilities> capabilities(String meetingId) async {
    final gate = holdCapabilities;
    if (gate != null) {
      holdCapabilities = null;
      return gate.future;
    }
    return const LiveMeetingCapabilities(
      isHost: false,
      canJoin: true,
      canManageParticipants: false,
      canManageInvitations: false,
      canUseCopilot: true,
      canReadTranscript: true,
    );
  }

  @override
  Future<Map<String, dynamic>> transcript(
    String meetingId, {
    int after = 0,
    int take = 100,
  }) async => {'items': const [], 'nextAfter': after, 'hasMore': false};

  @override
  Future<Map<String, dynamic>> copilot(String meetingId) async => {
    'meetingId': meetingId,
    'isBusy': false,
    'transcriptSequence': 0,
    'analyzedSequence': 0,
    'suggestions': const [],
    'evidenceScopeId': 'scope-1',
  };

  @override
  Future<Map<String, dynamic>> ask(String meetingId, String question) async {
    askCalls++;
    final gate = holdAsk;
    if (gate != null) {
      holdAsk = null;
      return gate.future;
    }
    if (failNextAsk) {
      failNextAsk = false;
      throw const LiveMeetingException('Network error', status: 503);
    }
    return {
      'suggestions': const [],
      'evidenceScopeId': 'scope-1',
      'answer': {'text': 'Echo: $question'},
    };
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  Future<void> pumpPanel(
    WidgetTester tester,
    MeetingIntelligenceController controller,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: MeetingIntelligencePanel(controller: controller)),
      ),
    );
    await controller.refresh();
    await tester.pump();
  }

  testWidgets(
    'Enter-to-send shows submitted "Hi" immediately and renders answer',
    (tester) async {
      final repo = _FakeMeetingRepo();
      final askGate = Completer<Map<String, dynamic>>();
      repo.holdAsk = askGate;
      final controller = MeetingIntelligenceController(
        meetingId: 'm-1',
        repository: repo,
      );
      addTearDown(controller.dispose);

      await pumpPanel(tester, controller);
      final field = find.byType(TextField);
      await tester.enterText(field, 'Hi');
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();

      // Immediately visible with sending status & deduplication.
      expect(find.text('Hi'), findsWidgets);
      expect(find.text('Sending question...'), findsOneWidget);

      // Duplicate send while acting is ignored.
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(repo.askCalls, 1);

      // Answer renders and clears composer.
      askGate.complete({
        'suggestions': const [],
        'evidenceScopeId': 'scope-1',
        'answer': {'text': 'Hello! How can I help?'},
      });
      await tester.pumpAndSettle();

      expect(find.text('Hello! How can I help?'), findsOneWidget);
      expect(find.text('Answer received.'), findsOneWidget);
      final tf = tester.widget<TextField>(field);
      expect(tf.controller?.text, isEmpty);
    },
  );

  testWidgets('failed button submission retains draft and shows honest error', (
    tester,
  ) async {
    final repo = _FakeMeetingRepo()..failNextAsk = true;
    final controller = MeetingIntelligenceController(
      meetingId: 'm-2',
      repository: repo,
    );
    addTearDown(controller.dispose);

    await pumpPanel(tester, controller);
    final field = find.byType(TextField);
    await tester.enterText(field, 'Hi');
    await tester.tap(find.byTooltip('Ask Jarvis'));
    await tester.pumpAndSettle();

    expect(
      find.text('Request could not be confirmed. Your draft is retained.'),
      findsOneWidget,
    );
    final tf = tester.widget<TextField>(field);
    expect(tf.controller?.text, 'Hi');
  });

  test('repository replacement blocks a question not yet authorized', () async {
    final old = _FakeMeetingRepo();
    final next = _FakeMeetingRepo();
    final controller = MeetingIntelligenceController(
      meetingId: 'm-3',
      repository: old,
    );
    addTearDown(controller.dispose);
    await controller.refresh();
    final capabilities = await old.capabilities('m-3');
    final gate = Completer<LiveMeetingCapabilities>();
    old.holdCapabilities = gate;
    final action = controller.ask('Old question');
    controller.replaceRepository(next);
    expect(controller.canUseCopilot, isFalse);
    gate.complete(capabilities);
    await action;
    expect(old.askCalls, 0);
    expect(next.askCalls, 0);
    expect(controller.lastAskResponseReceived, isFalse);
  });

  test(
    'late answer from replaced repository is discarded, never replayed',
    () async {
      final old = _FakeMeetingRepo();
      final next = _FakeMeetingRepo();
      final controller = MeetingIntelligenceController(
        meetingId: 'm-4',
        repository: old,
      );
      addTearDown(controller.dispose);
      await controller.refresh();
      final gate = Completer<Map<String, dynamic>>();
      old.holdAsk = gate;
      final action = controller.ask('Old question');
      await Future<void>.delayed(Duration.zero);
      expect(old.askCalls, 1);
      controller.replaceRepository(next);
      gate.complete({
        'suggestions': const [],
        'evidenceScopeId': 'scope-1',
        'answer': {'text': 'Old answer'},
      });
      await action;
      expect(controller.answer, isNull);
      expect(next.askCalls, 0);
      expect(controller.lastAskResponseReceived, isFalse);
    },
  );
}
