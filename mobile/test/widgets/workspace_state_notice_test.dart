import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syntrace/shared/widgets/error_state_view.dart';
import 'package:syntrace/shared/widgets/design_system/workspace_loading_placeholder.dart';

void main() {
  testWidgets('compact error view remains usable in light and dark modes', (
    tester,
  ) async {
    for (final theme in [ThemeData.light(), ThemeData.dark()]) {
      var retried = false;
      await tester.pumpWidget(
        MaterialApp(
          theme: theme,
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 320,
                height: 220,
                child: ErrorStateView(
                  message:
                      'Could not load workspace records. Please try again.',
                  onRetry: () => retried = true,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Retry'));
      await tester.pump();
      expect(retried, isTrue);
      expect(tester.takeException(), isNull);
    }
  });
  testWidgets('loading placeholder fits narrow mobile width', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.topCenter,
            child: SizedBox(width: 320, child: WorkspaceLoadingPlaceholder()),
          ),
        ),
      ),
    );
    expect(tester.takeException(), isNull);
  });
}
