import 'package:flutter_test/flutter_test.dart';
import 'package:syntrace/core/router/routes.dart';
import 'package:syntrace/core/services/session_navigation_service.dart';

void main() {
  test('first-time organization manager enters onboarding', () {
    expect(
      SessionNavigationService.destinationFor(
        isOrganizationManager: true,
        onboardingCompleted: null,
      ),
      AppRoutes.onboarding,
    );
    expect(
      SessionNavigationService.destinationFor(
        isOrganizationManager: true,
        onboardingCompleted: false,
      ),
      AppRoutes.onboarding,
    );
  });
  test('completed manager skips onboarding', () {
    expect(
      SessionNavigationService.destinationFor(
        isOrganizationManager: true,
        onboardingCompleted: true,
      ),
      AppRoutes.dashboard,
    );
  });
  test('employees never enter workspace setup', () {
    for (final completed in <bool?>[null, false, true]) {
      expect(
        SessionNavigationService.destinationFor(
          isOrganizationManager: false,
          onboardingCompleted: completed,
        ),
        AppRoutes.dashboard,
      );
    }
  });
}
