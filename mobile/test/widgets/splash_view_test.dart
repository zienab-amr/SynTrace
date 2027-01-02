import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syntrace/features/splash/presentation/widgets/splash_view.dart';
import 'package:syntrace/shared/widgets/logo_mark.dart';

void main() {
  for (final size in [const Size(320, 568), const Size(844, 390)]) {
    for (final brightness in Brightness.values) {
      testWidgets('splash fits $size in $brightness with reduced motion', (
        tester,
      ) async {
        await tester.binding.setSurfaceSize(size);
        addTearDown(() => tester.binding.setSurfaceSize(null));
        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData(brightness: brightness),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(
                disableAnimations: true,
                textScaler: TextScaler.linear(2),
              ),
              child: child!,
            ),
            home: const SplashView(),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('SynTrace'), findsOneWidget);
        expect(find.text('Never lose the why.'), findsOneWidget);
        expect(find.text('Preparing your workspace'), findsNothing);
        final logo = tester.widget<LogoMark>(find.byType(LogoMark));
        expect(logo.size, greaterThanOrEqualTo(104));
        expect(
          tester.getCenter(find.byType(LogoMark)).dy,
          lessThan(tester.getCenter(find.text('SynTrace')).dy),
        );
        expect(find.byType(LinearProgressIndicator), findsNothing);
        expect(tester.takeException(), isNull);
      });
    }
  }

  testWidgets('normal motion shows an indeterminate loading indicator', (
    tester,
  ) async {
    await tester.pumpWidget(const MaterialApp(home: SplashView()));
    await tester.pump(const Duration(milliseconds: 500));
    final progress = tester.widget<LinearProgressIndicator>(
      find.byType(LinearProgressIndicator),
    );
    expect(progress.value, isNull);
    expect(tester.widget<LogoMark>(find.byType(LogoMark)).size, 152);
    expect(find.text('Preparing your workspace'), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
