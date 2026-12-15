import 'package:flutter/material.dart';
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
      expect(find.text('Engineering workspace'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
