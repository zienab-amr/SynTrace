import 'package:flutter_test/flutter_test.dart';
import 'package:syntrace/core/router/routes.dart';
import 'package:syntrace/core/services/session_navigation_service.dart';

void main() {
  test('first-time user with onboarding grant enters setup', () {
    expect(
      SessionNavigationService.destinationFor(
        canManageOnboarding: true,
        onboardingCompleted: null,
      ),
      AppRoutes.onboarding,
    );
    expect(
      SessionNavigationService.destinationFor(
        canManageOnboarding: true,
        onboardingCompleted: false,
      ),
      AppRoutes.onboarding,
    );
  });
  test('finished organization skips onboarding', () {
    expect(
      SessionNavigationService.destinationFor(
        canManageOnboarding: true,
        onboardingCompleted: true,
      ),
      AppRoutes.dashboard,
    );
  });
  test('users without onboarding grant never enter setup', () {
    for (final completed in <bool?>[null, false, true]) {
      expect(
        SessionNavigationService.destinationFor(
          canManageOnboarding: false,
          onboardingCompleted: completed,
        ),
        AppRoutes.dashboard,
      );
    }
  });
}
