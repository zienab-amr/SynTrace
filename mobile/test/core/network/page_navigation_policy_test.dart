import 'package:flutter_test/flutter_test.dart';
import 'package:syntrace/core/router/routes.dart';
import 'package:syntrace/shared/widgets/layouts/page_navigation_policy.dart';

void main() {
  test(
    'desktop workspace sections retain back navigation for detail pages',
    () {
      expect(
        PageNavigationPolicy.isWorkspaceSection(AppRoutes.employees),
        isTrue,
      );
      expect(
        PageNavigationPolicy.isWorkspaceSection(AppRoutes.settings),
        isTrue,
      );
      expect(
        PageNavigationPolicy.isWorkspaceSection('/projects/clients'),
        isTrue,
      );
      expect(PageNavigationPolicy.isWorkspaceSection('/projects/123'), isFalse);
      expect(
        PageNavigationPolicy.isWorkspaceSection(AppRoutes.createProject),
        isFalse,
      );
    },
  );
  test('root tabs do not show redundant back arrows', () {
    for (final path in [
      AppRoutes.dashboard,
      AppRoutes.projects,
      AppRoutes.chat,
      AppRoutes.graph,
      AppRoutes.workspace,
      AppRoutes.login,
    ]) {
      expect(PageNavigationPolicy.isSecondary(path), isFalse);
    }
  });
  test(
    'secondary routes get back arrows and meaningful direct-link fallback',
    () {
      for (final path in [
        AppRoutes.roles,
        AppRoutes.employees,
        AppRoutes.tasks,
        AppRoutes.settings,
        '/projects/clients',
        '/projects/:id',
      ]) {
        expect(PageNavigationPolicy.isSecondary(path), isTrue);
      }
      expect(
        PageNavigationPolicy.fallback('/projects/123'),
        AppRoutes.projects,
      );
      expect(
        PageNavigationPolicy.fallback(AppRoutes.roles),
        AppRoutes.workspace,
      );
    },
  );
}
