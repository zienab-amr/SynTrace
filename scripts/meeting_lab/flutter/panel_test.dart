// Lab-only target. The generated data contains synthetic .NET responses only.
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syntrace/features/live_meetings/data/models/live_meeting_capabilities.dart';
import 'package:syntrace/features/live_meetings/data/repositories/live_meeting_repository.dart';
import 'package:syntrace/features/live_meetings/presentation/cubit/meeting_intelligence_controller.dart';
import 'package:syntrace/features/live_meetings/presentation/widgets/copilot/meeting_intelligence_panel.dart';
import 'package:syntrace/core/theme/app_theme_extension.dart';
import 'lab_data.dart';

class Replay implements LiveMeetingRepository {
  Map state = {};
  bool permitted = true;
  @override
  bool get isCurrent => true;
  @override
  Future<LiveMeetingCapabilities> capabilities(String id) async =>
      LiveMeetingCapabilities(isHost: true, canJoin: true,
        canManageParticipants: false, canManageInvitations: false,
        canUseCopilot: permitted, canReadTranscript: false);
  @override
  Future<Map> copilot(String id) async => state;
  @override
  void dispose() {}
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

const labels = {
  'ask_client': 'Ask the client', 'missing': 'Missing requirement',
  'conflict': 'Conflict', 'reminder': 'Reminder', 'risk': 'Risk',
  'unverified': 'Unverified',
};

void main() {
  // BINDING
  testWidgets('Live suggestions with RTL quotes, evidence and revoked access', (tester) async {
    final replay = Replay();
    const live = String.fromEnvironment('LAB_FRAMES');
    final states = live.isEmpty ? jsonDecode(utf8.decode(base64Decode(payload))) as List : [];
    if (live.isNotEmpty) File('$live/ready').writeAsStringSync('ready');
    final controller = MeetingIntelligenceController(
        meetingId: 'demo', repository: replay);
    final seen = <String>{};
    await tester.pumpWidget(MaterialApp(
        theme: ThemeData(extensions: const [AppThemeExtension.light]),
        home: Scaffold(body: SafeArea(child: MeetingIntelligencePanel(controller: controller)))));
    for (var i = 0; i < (live.isEmpty ? states.length : 3); i++) {
      final incoming = live.isEmpty ? states[i] : await tester.runAsync(() async {
        final file = File('$live/frame-$i');
        for (var attempt = 0; attempt < 3000; attempt++) {
          if (file.existsSync()) return jsonDecode(file.readAsStringSync()) as Map;
          await Future<void>.delayed(const Duration(milliseconds: 100));
        }
        throw StateError('Missing frame');
      });
      final state = incoming as Map;
      debugPrint('LAB Flutter update ${i+1} received');
      replay.state = state;
      await controller.refresh();
      await tester.pumpAndSettle();
      expect(controller.error, isNull);
      expect(controller.analyzedSequence, state['transcriptSequence']);
      for (final row in state['suggestions']) {
        final kind = row['kind'] as String;
        if (!seen.add(kind)) continue;
        debugPrint('LAB Flutter locating $kind');
        final label = find.text(labels[kind]!);
        await tester.scrollUntilVisible(label, 170, scrollable: find.byType(Scrollable).first);
        await tester.pumpAndSettle();
        expect(label, findsOneWidget);
        final card = find.ancestor(of: label, matching: find.byType(Card)).first;
        Finder inCard(String text) =>
            find.descendant(of: card, matching: find.text(text, findRichText: true));
        expect(inCard(row['text'] as String), findsWidgets);
        if (row['quote'] is String && (row['quote'] as String).isNotEmpty) {
          expect(inCard(row['quote'] as String), findsOneWidget);
        }
        final lines = row['lines'] as List?;
        if (lines != null && lines.isNotEmpty) {
          expect(inCard('Evidence lines: ${lines.join(', ')}'), findsOneWidget);
        }
        if (row['ref'] is Map) {
          final link = find.descendant(of: card, matching: find.text('View source evidence'));
          expect(link, findsOneWidget);
          await tester.ensureVisible(link);
          await tester.pumpAndSettle();
          await tester.tap(link);
          await tester.pumpAndSettle();
          final source = row['ref'] as Map;
          final referenceId = inCard('Reference ID: ${source['id']}');
          expect(inCard(source['text'] as String), findsWidgets);
          expect(referenceId, findsWidgets);
          await tester.ensureVisible(link);
          await tester.pumpAndSettle();
          await tester.tap(link);
          await tester.pumpAndSettle();
          expect(referenceId, findsNothing);
          debugPrint('LAB Flutter evidence $kind opened and closed');
        }
        expect(tester.takeException(), isNull);
        debugPrint('LAB Flutter card $kind ok');
      }
      if (live.isNotEmpty) File('$live/ack-$i').writeAsStringSync('${seen.length}');
    }
    expect(seen, labels.keys.toSet());
    replay.permitted = false;
    await controller.refresh();
    await tester.pumpAndSettle();
    expect(controller.suggestions, isEmpty);
    for (final label in labels.values) {
      expect(find.text(label), findsNothing);
    }
    await tester.pumpWidget(const SizedBox.shrink());
    controller.dispose();
    debugPrint('LAB Flutter six cards and revocation passed');
  }, timeout: const Timeout(Duration(minutes: 16)));
}
