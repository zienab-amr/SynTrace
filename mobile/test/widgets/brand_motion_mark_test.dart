import 'dart:convert';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lottie/lottie.dart';
import 'package:syntrace/shared/widgets/brand_motion_mark.dart';
import 'package:syntrace/shared/widgets/logo_mark.dart';
import 'package:syntrace/features/onboarding/presentation/widgets/onboarding_navigation.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('Reduced motion keeps the mark without a Lottie player', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: MediaQuery(
            data: MediaQueryData(disableAnimations: true),
            child: BrandMotionMark(),
          ),
        ),
      ),
    );
    expect(find.byType(LogoMark), findsOneWidget);
    expect(find.byType(LottieBuilder), findsNothing);
  });
  test('Local brand motion is a finite shape-only JSON asset', () async {
    final value =
        jsonDecode(await rootBundle.loadString(BrandMotionMark.asset))
            as Map<String, dynamic>;
    expect(value['fr'], 30);
    expect(value['op'], 60);
    expect(value['assets'], isEmpty);
    expect(value['layers'], isNotEmpty);
  });
  testWidgets('Onboarding actions fit a narrow view and preserve callbacks', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 560);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    var next = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MediaQuery(
            data: const MediaQueryData(
              size: Size(320, 560),
              textScaler: TextScaler.linear(1.5),
            ),
            child: OnboardingNavigation(
              canGoBack: true,
              canGoNext: true,
              isLastStep: true,
              onBack: () {},
              onNext: () => next++,
              onSkip: () {},
            ),
          ),
        ),
      ),
    );
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('Get Started'));
    expect(next, 1);
  });
}
