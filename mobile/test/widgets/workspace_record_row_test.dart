import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syntrace/shared/widgets/design_system/workspace_record_row.dart';

void main() {
  for (final width in [320.0, 900.0]) {
    testWidgets('record row remains usable at width $width', (tester) async {
      await tester.binding.setSurfaceSize(Size(width + 30, 600));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      var taps = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: width,
                child: WorkspaceRecordRow(
                  title: 'A long workspace record name',
                  subtitle: 'Contact or description',
                  icon: Icons.folder_outlined,
                  status: const Text('Active'),
                  metadata: const Text('Jira linked'),
                  onTap: () => taps++,
                ),
              ),
            ),
          ),
        ),
      );
      expect(tester.takeException(), isNull);
      expect(find.text('Active'), findsOneWidget);
      expect(find.text('Jira linked'), findsOneWidget);
      await tester.tap(find.text('A long workspace record name'));
      expect(taps, 1);
    });
  }
}
