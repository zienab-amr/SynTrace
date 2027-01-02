import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syntrace/features/traceability/presentation/widgets/requirement_matrix_record_card.dart';

void main() {
  for (final brightness in Brightness.values) {
    testWidgets('Compact evidence stays readable in $brightness', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(320, 720));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      var opens = 0;
      var graphs = 0;
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(brightness: brightness),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(1.5)),
            child: child!,
          ),
          home: Scaffold(
            body: ListView(
              children: [
                RequirementMatrixRecordCard(
                  requirement:
                      'The application must verify access before displaying evidence.',
                  source: 'Approved specification Â· Version 2',
                  sections: const [
                    (title: 'Jira tasks', content: Text('Restricted access')),
                    (
                      title: 'GitHub evidence',
                      content: Text('Confirmed commits: Not available'),
                    ),
                    (
                      title: 'Testing coverage',
                      content: Text('Manual reported evidence'),
                    ),
                  ],
                  onOpen: () => opens++,
                  onGraph: () => graphs++,
                ),
              ],
            ),
          ),
        ),
      );
      await tester.tap(find.text('Evidence overview'));
      await tester.pumpAndSettle();
      expect(find.text('Restricted access'), findsOneWidget);
      expect(find.text('Confirmed commits: Not available'), findsOneWidget);
      expect(find.text('Manual reported evidence'), findsOneWidget);
      await tester.ensureVisible(find.text('Open requirement'));
      await tester.pumpAndSettle();
      expect(find.text('Open requirement').hitTestable(), findsOneWidget);
      await tester.tap(find.text('Open requirement'));
      expect(opens, 1);
      await tester.ensureVisible(find.text('View graph'));
      await tester.pumpAndSettle();
      expect(find.text('View graph').hitTestable(), findsOneWidget);
      await tester.tap(find.text('View graph'));
      expect(graphs, 1);
      expect(tester.takeException(), isNull);
    });
  }
  testWidgets('Graph action is omitted when not supplied', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: RequirementMatrixRecordCard(
            requirement: 'Requirement',
            source: 'Version 1',
            sections: const [],
            onOpen: () {},
          ),
        ),
      ),
    );
    expect(find.text('View graph'), findsNothing);
    expect(find.text('Open requirement'), findsOneWidget);
  });
}
