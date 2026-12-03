import 'package:syntrace/core/router/routes.dart';

class PageNavigationPolicy {
  PageNavigationPolicy._();
  static bool isSecondary(String? path) =>
      path != null &&
      !{
        AppRoutes.splash,
        AppRoutes.intro,
        AppRoutes.login,
        AppRoutes.signup,
        AppRoutes.verifyOtp,
        AppRoutes.forgotPassword,
        AppRoutes.onboarding,
        AppRoutes.dashboard,
        AppRoutes.projects,
        AppRoutes.chat,
        AppRoutes.graph,
        AppRoutes.workspace,
      }.contains(path);

  static String fallback(String? path) {
    if (path != null && path.startsWith('${AppRoutes.projects}/')) {
      return AppRoutes.projects;
    }
    return AppRoutes.workspace;
  }
}
