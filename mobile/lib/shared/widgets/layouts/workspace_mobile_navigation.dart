import 'package:syntrace/shared/widgets/web_icon.dart';
import 'package:material_ui/material_ui.dart';
import 'package:syntrace/core/theme/app_theme_extension.dart';

/// A presentation-only destination. The shell supplies authorized entries.
class WorkspaceMobileDestination {
  const WorkspaceMobileDestination({
    required this.route,
    required this.label,
    required this.icon,
    required this.selected,
  });

  final String route;
  final String label;
  final IconData icon;
  final bool selected;
}

class WorkspaceMobileNavigation extends StatelessWidget {
  const WorkspaceMobileNavigation({
    super.key,
    required this.destinations,
    required this.onNavigate,
    required this.onMore,
  });

  final List<WorkspaceMobileDestination> destinations;
  final ValueChanged<String> onNavigate;
  final VoidCallback onMore;

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final scheme = Theme.of(context).colorScheme;
    if (destinations.isEmpty) {
      return SafeArea(
        top: false,
        child: TextButton.icon(
          onPressed: onMore,
          icon: const WebIcon(Icons.apps_rounded),
          label: const Text('Workspace navigation'),
        ),
      );
    }
    final activeIndex = destinations.indexWhere((entry) => entry.selected);
    final selected = activeIndex < 0 ? destinations.length : activeIndex;

    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.surface,
        border: Border(top: BorderSide(color: colors.border)),
      ),
      child: NavigationBarTheme(
        data: NavigationBarTheme.of(context).copyWith(
          height: 64,
          backgroundColor: colors.surface,
          surfaceTintColor: Colors.transparent,
          elevation: 0,
          indicatorColor: colors.selected,
          indicatorShape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
          labelTextStyle: WidgetStateProperty.resolveWith(
            (states) => context.appText.labelSmall?.copyWith(
              color: states.contains(WidgetState.selected)
                  ? scheme.primary
                  : colors.textSecondary,
              fontWeight: states.contains(WidgetState.selected)
                  ? FontWeight.w700
                  : FontWeight.w500,
            ),
          ),
        ),
        child: NavigationBar(
          animationDuration: MediaQuery.disableAnimationsOf(context)
              ? Duration.zero : const Duration(milliseconds: 210),
          selectedIndex: selected,
          labelBehavior: MediaQuery.textScalerOf(context).scale(1) > 1.25 ||
                  (MediaQuery.sizeOf(context).width < 360 && destinations.length >= 4)
              ? NavigationDestinationLabelBehavior.onlyShowSelected
              : NavigationDestinationLabelBehavior.alwaysShow,
          onDestinationSelected: (index) {
            if (index == destinations.length) {
              onMore();
            } else if (!destinations[index].selected) {
              onNavigate(destinations[index].route);
            }
          },
          destinations: [
            for (final entry in destinations)
              NavigationDestination(
                key: ValueKey(entry.route),
                icon: WebIcon(entry.icon, size: 21),
                selectedIcon: WebIcon(entry.icon, size: 22, color: scheme.primary),
                label: entry.label,
                tooltip: entry.label,
              ),
            const NavigationDestination(
              key: ValueKey('workspace-more'),
              icon: WebIcon(Icons.apps_rounded),
              label: 'More',
              tooltip: 'More workspace destinations',
            ),
          ],
        ),
      ),
    );
  }
}
