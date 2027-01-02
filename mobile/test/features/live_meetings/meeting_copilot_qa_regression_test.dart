import 'dart:async';

import 'package:material_ui/material_ui.dart';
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

class _OfflineProgress extends _FakeMeetingRepo {
  bool granted = false;
  bool pending = true;
  int reads = 0;

  @override
  Future<LiveMeetingCapabilities> capabilities(String meetingId) async =>
      LiveMeetingCapabilities(
        isHost: false,
        canJoin: true,
        canManageParticipants: false,
        canManageInvitations: false,
        canUseCopilot: granted,
        canReadTranscript: false,
      );

  @override
  Future<Map<String, dynamic>> copilot(String meetingId) async {
    reads++;
    return {
      ..._frame(),
      'analyzedSequence': pending ? 0 : 1,
      if (pending) 'suggestions': const [],
    };
  }
}

class _SlowReads extends _FakeMeetingRepo {
  final page = Completer<Map<String, dynamic>>();
  final cards = Completer<Map<String, dynamic>>();
  int pages = 0;
  int assistantReads = 0;

  @override
  Future<Map<String, dynamic>> transcript(
    String meetingId, {int after = 0, int take = 100}
  ) {
    pages++;
    return page.future;
  }

  @override
  Future<Map<String, dynamic>> copilot(String meetingId) {
    assistantReads++;
    return cards.future;
  }
}

Map<String, dynamic> _frame() => {
  'meetingId': 'room', 'isBusy': false, 'transcriptSequence': 1,
  'analyzedSequence': 1, 'evidenceScopeId': 'latest',
  'suggestions': [
    {'id': 'risk-1', 'kind': 'risk', 'done': false, 'text': 'No backup before migration.'},
  ],
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('pending analysis falls back to reads until the result arrives', (
    tester,
  ) async {
    final repo = _OfflineProgress();
    final controller = MeetingIntelligenceController(meetingId: 'room', repository: repo);
    try {
      // Start without any readable streams so this test never opens a socket.
      await controller.initialize();
      repo.granted = true;
      await controller.refresh();
      expect(controller.awaitingAnalysis, isTrue);
      expect(repo.reads, 1);
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(body: MeetingIntelligencePanel(controller: controller)),
      ));
      expect(find.text('No pending suggestions.'), findsNothing);
      expect(find.text('Jarvis is analyzing the conversation...'), findsOneWidget);
      await tester.pump(const Duration(seconds: 3));
      expect(repo.reads, 1);
      repo.pending = false;
      await tester.pump(const Duration(seconds: 1));
      expect(repo.reads, 2);
      expect(controller.awaitingAnalysis, isFalse);
      expect(controller.suggestions.single['id'], 'risk-1');
      await tester.pump(const Duration(seconds: 8));
      expect(repo.reads, 2);
      expect(repo.askCalls, 0);
      await tester.pumpWidget(const SizedBox.shrink());
    } finally {
      controller.dispose();
    }
  });

  test('cards arrive while a long transcript is still loading', () async {
    final repo = _SlowReads();
    final controller = MeetingIntelligenceController(meetingId: 'room', repository: repo);
    addTearDown(controller.dispose);
    final pending = controller.refresh();
    await Future<void>.delayed(Duration.zero);
    expect(repo.pages, 1);
    expect(repo.assistantReads, 1);
    repo.cards.complete(_frame());
    await Future<void>.delayed(Duration.zero);
    expect(controller.suggestions.single['id'], 'risk-1');
    expect(controller.transcript, isEmpty);
    repo.page.complete({'items': [], 'nextAfter': 0, 'hasMore': false});
    await pending;
    expect(controller.error, isNull);
  });

  test('permission failure closes the view before the other response arrives', () async {
    final repo = _SlowReads();
    final controller = MeetingIntelligenceController(meetingId: 'room', repository: repo);
    addTearDown(controller.dispose);
    final pending = controller.refresh();
    await Future<void>.delayed(Duration.zero);
    repo.page.completeError(const LiveMeetingException('Access changed', status: 403));
    await Future<void>.delayed(Duration.zero);
    expect(controller.canUseCopilot, isFalse);
    repo.cards.complete(_frame());
    await pending;
    expect(controller.suggestions, isEmpty);
    expect(controller.error, 'Access changed');
  });

  test('a SignalR burst coalesces into one follow-up pair of reads', () async {
    final repo = _SlowReads();
    final controller = MeetingIntelligenceController(meetingId: 'room', repository: repo);
    addTearDown(controller.dispose);
    final pending = controller.refresh();
    await Future<void>.delayed(Duration.zero);
    for (var n = 0; n < 25; n++) {
      await controller.refresh();
    }
    expect(repo.assistantReads, 1);
    repo.cards.complete(_frame());
    repo.page.complete({'items': [], 'nextAfter': 0, 'hasMore': false});
    await pending;
    expect(repo.assistantReads, 2);
    expect(repo.pages, 2);
    expect(controller.suggestions, hasLength(1));
  });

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
