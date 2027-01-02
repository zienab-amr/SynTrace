import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syntrace/shared/widgets/design_system/app_expansion_tile.dart';

void main() {
  for (final width in [320.0, 390.0, 768.0, 1440.0]) {
    for (final brightness in Brightness.values) {
      testWidgets('Expansion tile supports $width and $brightness', (
        tester,
      ) async {
        tester.view.physicalSize = Size(width, 900);
        tester.view.devicePixelRatio = 1;

        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData(brightness: brightness),
            home: Scaffold(
              body: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  Container(
                    decoration: BoxDecoration(
                      color: brightness == Brightness.dark
                          ? Colors.black
                          : Colors.white,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: Colors.grey),
                    ),
                    child: const AppExpansionTile(
                      title: Text('Requirement evidence'),
                      subtitle: Text('Review approved evidence'),
                      expandedCrossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'This requirement is linked to verified '
                          'implementation and testing evidence.',
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        );

        expect(tester.takeException(), isNull);

        await tester.tap(find.text('Requirement evidence'));
        await tester.pumpAndSettle();

        expect(find.textContaining('verified implementation'), findsOneWidget);

        expect(tester.takeException(), isNull);

        await tester.tap(find.text('Requirement evidence'));
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
      });
    }
  }
}
