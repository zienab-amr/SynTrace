import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syntrace/shared/widgets/layouts/workspace_mobile_navigation.dart';

void main() {
  const home = WorkspaceMobileDestination(
    route: '/dashboard',
    label: 'Home',
    icon: Icons.home,
    selected: true,
  );
  const projects = WorkspaceMobileDestination(
    route: '/projects',
    label: 'Projects',
    icon: Icons.folder,
    selected: false,
  );
  Widget page(
    List<WorkspaceMobileDestination> entries,
    ValueChanged<String> onNavigate,
    VoidCallback onMore,
  ) => MaterialApp(
    home: Scaffold(
      bottomNavigationBar: WorkspaceMobileNavigation(
        destinations: entries,
        onNavigate: onNavigate,
        onMore: onMore,
      ),
    ),
  );

  testWidgets('Only provided destinations are available', (tester) async {
    String? opened;
    var more = 0;
    await tester.pumpWidget(
      page([home, projects], (v) => opened = v, () => more++),
    );
    expect(find.byKey(const ValueKey('/tasks')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('/projects')));
    expect(opened, '/projects');
    await tester.tap(find.byTooltip('More workspace destinations'));
    expect(more, 1);
  });

  testWidgets('Current destination does not duplicate navigation', (
    tester,
  ) async {
    var taps = 0;
    await tester.pumpWidget(page([home], (_) => taps++, () {}));
    await tester.tap(find.byKey(const ValueKey('/dashboard')));
    expect(taps, 0);
  });

  testWidgets('Secondary route selects More with no false Home selection', (
    tester,
  ) async {
    const inactiveHome = WorkspaceMobileDestination(
      route: '/dashboard',
      label: 'Home',
      icon: Icons.home,
      selected: false,
    );
    await tester.pumpWidget(page([inactiveHome, projects], (_) {}, () {}));
    expect(
      tester.widget<NavigationBar>(find.byType(NavigationBar)).selectedIndex,
      2,
    );
  });

  testWidgets('Five destinations fit a compact viewport', (tester) async {
    await tester.binding.setSurfaceSize(const Size(320, 640));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    const entries = [
      home,
      projects,
      WorkspaceMobileDestination(
        route: '/tasks',
        label: 'Tasks',
        icon: Icons.task,
        selected: false,
      ),
      WorkspaceMobileDestination(
        route: '/chat',
        label: 'Jarvis',
        icon: Icons.chat,
        selected: false,
      ),
    ];
    await tester.pumpWidget(page(entries, (_) {}, () {}));
    expect(find.byType(NavigationDestination), findsNWidgets(5));
    expect(tester.takeException(), isNull);
  });
}
