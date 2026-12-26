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

  static bool isWorkspaceSection(String? path) => const {
    AppRoutes.dashboard,
    AppRoutes.projects,
    '/projects/clients',
    AppRoutes.employees,
    AppRoutes.knowledgeLibrary,
    AppRoutes.meetings,
    AppRoutes.meetingAi,
    AppRoutes.liveMeetings,
    AppRoutes.traceability,
    AppRoutes.jiraWrite,
    AppRoutes.graph,
    AppRoutes.notifications,
    AppRoutes.tasks,
    AppRoutes.jiraActivity,
    AppRoutes.chat,
    AppRoutes.settings,
    AppRoutes.profile,
    AppRoutes.roles,
    AppRoutes.audit,
  }.contains(path);

  static String fallback(String? path) {
    if (path != null && path.startsWith('${AppRoutes.projects}/')) {
      return AppRoutes.projects;
    }
    return AppRoutes.workspace;
  }
}
