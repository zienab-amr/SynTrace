import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syntrace/shared/widgets/layouts/compact_refresh_list.dart';

void main() {
  for (final count in [0, 1]) {
    testWidgets('pull to refresh works with $count items', (tester) async {
      var calls = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: CompactRefreshList(
              onRefresh: () async {
                calls++;
              },
              itemCount: count,
              itemBuilder: (context, index) =>
                  const ListTile(title: Text('Source')),
              empty: const Text('Empty'),
            ),
          ),
        ),
      );
      expect(find.text(count == 0 ? 'Empty' : 'Source'), findsOneWidget);
      await tester.drag(find.byType(ListView), const Offset(0, 400));
      await tester.pumpAndSettle();
      expect(calls, 1);
    });
  }
}
