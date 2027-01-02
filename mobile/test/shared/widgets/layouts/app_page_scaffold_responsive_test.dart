import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:syntrace/core/router/routes.dart';
import 'package:syntrace/shared/widgets/layouts/app_page_scaffold.dart';

void main() {
  for (final size in const [Size(320, 568), Size(390, 844), Size(768, 1024)]) {
    testWidgets('workspace page scrolls without duplicate back at $size', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final router = GoRouter(
        initialLocation: AppRoutes.settings,
        routes: [
          GoRoute(
            path: AppRoutes.settings,
            builder: (_, _) => const AppPageScaffold(
              title: 'Settings',
              showBackButton: true,
              scrollable: true,
              child: Column(
                children: [
                  SizedBox(height: 1000, child: Text('First section')),
                  Text('Last section'),
                ],
              ),
            ),
          ),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(MaterialApp.router(routerConfig: router));
      await tester.pumpAndSettle();
      expect(find.byTooltip('Go back'), findsNothing);
      await tester.scrollUntilVisible(
        find.text('Last section'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      expect(find.text('Last section').hitTestable(), findsOneWidget);
      expect(find.text('Last section').hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
