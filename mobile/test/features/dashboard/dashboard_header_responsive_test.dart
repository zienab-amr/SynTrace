import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syntrace/features/dashboard/presentation/widgets/dashboard_header.dart';

void main() {
  for (final brightness in Brightness.values) {
    testWidgets('Dashboard heading fits compact width in $brightness', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(320, 640));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(brightness: brightness),
          home: const Scaffold(
            body: Padding(
              padding: EdgeInsets.all(16),
              child: DashboardHeader(
                name: 'Rodaina Mohamed Hashim',
                companyName: 'Engineering workspace',
              ),
            ),
          ),
        ),
      );

      expect(find.text('Welcome back, Rodaina Mohamed Hashim'), findsOneWidget);
      expect(find.text('JARVIS · AI ASSISTANT'), findsOneWidget);
      expect(
        find.text(
          'Monitor delivery, capture knowledge, and run team operations with Jarvis.',
        ),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('Dashboard without Jarvis access preserves greeting', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(320, 640));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: DashboardHeader(
            name: 'Rodaina Mohamed Hashim',
            companyName: 'Engineering workspace',
            allows: (_) => false,
          ),
        ),
      ),
    );

    expect(find.text('Welcome back, Rodaina Mohamed Hashim'), findsOneWidget);
    expect(find.text('Engineering workspace'), findsOneWidget);
    expect(find.text('JARVIS · AI ASSISTANT'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
