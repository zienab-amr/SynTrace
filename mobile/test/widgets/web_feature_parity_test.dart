import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syntrace/features/meetings/data/models/knowledge_source_model.dart';
import 'package:syntrace/features/meetings/presentation/widgets/list/meeting_card.dart';
import 'package:syntrace/features/projects/presentation/widgets/details/project_details_tabs.dart';

void main() {
  for (final width in [320.0, 900.0]) {
    testWidgets('compact meeting row at width $width', (tester) async {
      await tester.binding.setSurfaceSize(Size(width, 700));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      var taps = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MeetingCard(
              meeting: const KnowledgeSourceSummary(
                id: 'test-source',
                clientId: 'test-client',
                kind: KnowledgeSourceKind.meetingNotes,
                title: 'Planning review',
                version: 2,
                status: KnowledgeSourceStatus.awaitingReview,
                meetingMode: KnowledgeMeetingMode.online,
                meetingSourceType: KnowledgeMeetingSourceType.transcript,
              ),
              clientName: 'Test client',
              onTap: () => taps++,
            ),
          ),
        ),
      );
      expect(tester.takeException(), isNull);
      expect(find.text('Awaiting Review'), findsOneWidget);
      expect(find.text('Test client · Version 2'), findsOneWidget);
      await tester.tap(find.text('Planning review'));
      expect(taps, 1);
    });
  }
  testWidgets('project tabs retain all four sections at 320px', (tester) async {
    await tester.binding.setSurfaceSize(const Size(320, 700));

    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      MaterialApp(
        home: DefaultTabController(
          length: 4,
          child: Scaffold(
            body: Builder(
              builder: (context) => Align(
                alignment: Alignment.topCenter,
                child: ProjectDetailsTabs(
                  controller: DefaultTabController.of(context),
                ),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);

    expect(find.byType(Tab), findsNWidgets(4));

    expect(find.text('Overview'), findsOneWidget);
    expect(find.text('GitHub'), findsOneWidget);
    expect(find.text('Meeting notes'), findsOneWidget);
    expect(find.text('Knowledge'), findsOneWidget);

    expect(tester.widget<TabBar>(find.byType(TabBar)).isScrollable, isTrue);
  });
}
