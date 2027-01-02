import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syntrace/shared/widgets/layouts/app_page_scaffold.dart';

void main() {
  for (final size in const [
    Size(320, 568),
    Size(390, 844),
    Size(768, 1024),
    Size(1440, 900),
  ]) {
    testWidgets('heading and filters scroll with lazy results at $size', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      await tester.pumpWidget(
        MaterialApp(
          home: AppPageScaffold(
            title: 'Tasks & bugs',
            searchBar: const TextField(
              decoration: InputDecoration(hintText: 'Search issues'),
            ),
            filterBar: const Text('Filter results'),
            onRefresh: () async {},
            bodySlivers: [
              SliverList.builder(
                itemCount: 80,
                itemBuilder: (_, index) =>
                    SizedBox(height: 90, child: Text('Issue $index')),
              ),
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Tasks & bugs').hitTestable(), findsOneWidget);
      expect(find.text('Filter results').hitTestable(), findsOneWidget);
      expect(find.byType(CustomScrollView), findsOneWidget);
      // Drag from the header itself, not the issue list.
      await tester.drag(find.text('Filter results'), const Offset(0, -420));
      await tester.pumpAndSettle();
      expect(find.text('Tasks & bugs').hitTestable(), findsNothing);
      expect(find.text('Filter results').hitTestable(), findsNothing);
      await tester.scrollUntilVisible(
        find.text('Issue 79'),
        500,
        maxScrolls: 30,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      expect(find.text('Issue 79').hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
