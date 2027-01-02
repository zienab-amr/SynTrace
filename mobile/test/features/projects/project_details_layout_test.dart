import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syntrace/features/projects/presentation/widgets/details/project_details_layout.dart';

void main() {
  Widget buildPage() {
    return MaterialApp(
      home: ProjectDetailsLayout(
        title: 'DevSync',
        actions: [
          IconButton(
            tooltip: 'Live meetings',
            onPressed: () {},
            icon: const Icon(Icons.video_call_outlined),
          ),
        ],
        child: ListView.builder(
          itemCount: 60,
          itemBuilder: (_, index) =>
              SizedBox(height: 72, child: Text('Commit $index')),
        ),
      ),
    );
  }

  testWidgets('Mobile header collapses while scrolling and can reopen', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));

    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(buildPage());
    await tester.pumpAndSettle();

    expect(find.byTooltip('Live meetings'), findsOneWidget);

    await tester.drag(find.byType(ListView), const Offset(0, -350));

    await tester.pumpAndSettle();

    expect(find.byTooltip('Live meetings'), findsNothing);
    expect(find.text('DevSync'), findsOneWidget);

    await tester.tap(find.byTooltip('Show project actions'));

    await tester.pumpAndSettle();

    expect(find.byTooltip('Live meetings'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Desktop keeps project actions visible', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1440, 900));

    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(buildPage());
    await tester.pumpAndSettle();

    await tester.drag(find.byType(ListView), const Offset(0, -350));

    await tester.pumpAndSettle();

    expect(find.byTooltip('Live meetings'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
