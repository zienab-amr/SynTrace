import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syntrace/features/projects/presentation/widgets/details/project_section_switcher.dart';

void main() {
  Widget host(Map<String, WidgetBuilder> sections) => MaterialApp(
    home: Scaffold(
      body: ProjectSectionSwitcher(
        sections: sections,
        emptyMessage: 'Restricted',
      ),
    ),
  );
  testWidgets(
    'only selected section builds and switching preserves navigation',
    (tester) async {
      var secondBuilt = 0;
      await tester.pumpWidget(
        host({
          'All accessible': (_) => const Text('All records'),
          'Published': (_) {
            secondBuilt++;
            return const Text('Published records');
          },
        }),
      );
      expect(secondBuilt, 0);
      expect(find.text('All records'), findsOneWidget);
      await tester.tap(find.text('Published'));
      await tester.pumpAndSettle();
      expect(secondBuilt, greaterThan(0));
      expect(find.text('All records'), findsNothing);
      expect(find.text('Published records'), findsOneWidget);
    },
  );
  testWidgets('removed sections cannot render after permissions change', (
    tester,
  ) async {
    await tester.pumpWidget(
      host({'All accessible': (_) => const Text('Restricted records')}),
    );
    expect(find.text('Restricted records'), findsOneWidget);
    await tester.pumpWidget(
      host({'Published': (_) => const Text('Approved records')}),
    );
    expect(find.text('Restricted records'), findsNothing);
    expect(find.text('Approved records'), findsOneWidget);
    await tester.pumpWidget(host({}));
    expect(find.text('Approved records'), findsNothing);
    expect(find.text('Restricted'), findsOneWidget);
  });
}
