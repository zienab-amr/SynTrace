import 'package:syntrace/shared/widgets/design_system/app_expansion_tile.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:syntrace/core/models/user_model.dart';
import 'package:syntrace/core/permissions/permission_cubit.dart';
import 'package:syntrace/core/permissions/permission_route_policy.dart';
import 'package:syntrace/core/router/routes.dart';
import 'package:syntrace/core/services/current_user_service.dart';
import 'package:syntrace/core/theme/app_colors.dart';
import 'package:syntrace/core/theme/app_icons.dart';
import 'package:syntrace/core/theme/theme_controller.dart';
import 'package:syntrace/core/theme/web_workspace_metrics.dart';
import 'package:syntrace/features/projects/data/knowledge/project_knowledge_policy.dart';

import '../logo_mark.dart';
import '../user_avatar.dart';
import 'workspace_mobile_navigation.dart';

/// Shared adaptive shell for native and Flutter web. The router's Navigator
/// remains the same child when the flex direction changes on resize.
class WebParityShell extends StatefulWidget {
  final Widget child;
  const WebParityShell({super.key, required this.child});
  @override
  State<WebParityShell> createState() => _WebParityShellState();
}

class _WebParityShellState extends State<WebParityShell> {
  bool _navigationVisible = true;

  Future<void> _openMobileNavigation(List<_NavEntry> entries, Uri uri) async {
    final route = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (sheetContext) {
        final colors = Theme.of(sheetContext).colorScheme;
        Widget tile(_NavEntry entry) => ListTile(
          dense: true,
          minTileHeight: 48,
          contentPadding: const EdgeInsets.symmetric(horizontal: 10),
          selected: entry.selected(uri),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
          selectedTileColor: colors.primary.withValues(alpha: .10),
          leading: Icon(entry.icon, size: 19),
          title: Text(entry.label, style: const TextStyle(fontSize: 13)),
          trailing: entry.selected(uri)
              ? const Icon(Icons.check, size: 16)
              : null,
          onTap: () => Navigator.of(sheetContext).pop(entry.route),
        );
        return FractionallySizedBox(
          heightFactor: .86,
          child: SafeArea(
            top: false,
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 8, 6),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Navigate workspace',
                          style: Theme.of(sheetContext).textTheme.titleMedium,
                        ),
                      ),
                      IconButton(
                        tooltip: 'Close navigation',
                        onPressed: () => Navigator.pop(sheetContext),
                        icon: const Icon(Icons.close),
                      ),
                    ],
                  ),
                ),
                const Divider(height: 1),
                Expanded(
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(10, 4, 10, 12),
                    children: [
                      for (final group in const ['WORKSPACE', 'AI TOOLS'])
                        if (entries.any((entry) => entry.group == group)) ...[
                          Padding(
                            padding: const EdgeInsets.fromLTRB(10, 11, 10, 3),
                            child: Text(
                              group,
                              style: TextStyle(
                                fontSize: 10,
                                letterSpacing: .8,
                                fontWeight: FontWeight.w700,
                                color: colors.onSurfaceVariant,
                              ),
                            ),
                          ),
                          for (final entry in entries.where(
                            (entry) => entry.group == group,
                          ))
                            tile(entry),
                        ],
                      for (final group in const [
                        'KNOWLEDGE',
                        'WORK TRACKING',
                        'ACCESS CONTROL',
                        'ACCOUNT',
                      ])
                        if (entries.any((entry) => entry.group == group))
                          AppExpansionTile(
                            key: ValueKey(group),
                            initiallyExpanded: entries.any(
                              (entry) =>
                                  entry.group == group && entry.selected(uri),
                            ),
                            tilePadding: const EdgeInsets.symmetric(
                              horizontal: 10,
                            ),
                            childrenPadding: const EdgeInsets.only(
                              left: 8,
                              bottom: 4,
                            ),
                            shape: const Border(),
                            collapsedShape: const Border(),
                            title: Text(
                              group,
                              style: TextStyle(
                                fontSize: 11,
                                letterSpacing: .6,
                                fontWeight: FontWeight.w700,
                                color: colors.onSurfaceVariant,
                              ),
                            ),
                            children: [
                              for (final entry in entries.where(
                                (entry) => entry.group == group,
                              ))
                                tile(entry),
                            ],
                          ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
    if (!mounted || route == null) return;
    _navigateIfAllowed(route);
  }

  void _navigateIfAllowed(String route) {
    if (!mounted) return;
    final access = context.read<PermissionCubit>().state;
    final path = Uri.parse(route).path;
    if (path == AppRoutes.dashboard || path == AppRoutes.settings) {
      context.go(route);
      return;
    }
    if (access.snapshot == null) return;
    final allowed = path == AppRoutes.knowledgeLibrary
        ? ProjectKnowledgePolicy.canOpenLibrary(
            access.allows,
            access.isCompanyManager,
          )
        : PermissionRoutePolicy.canOpen(path, access.allows);
    if (allowed) context.go(route);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final permissions = context.watch<PermissionCubit>().state;
    bool can(String route) =>
        PermissionRoutePolicy.canOpen(route, permissions.allows);
    final entries = <_NavEntry>[
      const _NavEntry(
        'WORKSPACE',
        'Dashboard',
        AppIcons.dashboard,
        AppRoutes.dashboard,
      ),
      if (can(AppRoutes.projects))
        const _NavEntry(
          'WORKSPACE',
          'Projects',
          AppIcons.projects,
          AppRoutes.projects,
        ),
      if (can('/projects/clients'))
        const _NavEntry(
          'WORKSPACE',
          'Clients',
          AppIcons.clients,
          '/projects/clients',
        ),
      if (can(AppRoutes.employees))
        const _NavEntry(
          'ACCESS CONTROL',
          'Team',
          AppIcons.employees,
          AppRoutes.employees,
        ),
      if (ProjectKnowledgePolicy.canOpenLibrary(
        permissions.allows,
        permissions.isCompanyManager,
      ))
        const _NavEntry(
          'KNOWLEDGE',
          'Knowledge sources',
          AppIcons.projects,
          AppRoutes.knowledgeLibrary,
        ),
      if (can(AppRoutes.meetings))
        const _NavEntry(
          'KNOWLEDGE',
          'Meeting notes',
          AppIcons.meetings,
          AppRoutes.meetings,
        ),
      if (can(AppRoutes.graph))
        const _NavEntry(
          'KNOWLEDGE',
          'Knowledge Graph',
          AppIcons.graph,
          AppRoutes.graph,
        ),
      if (can(AppRoutes.tasks))
        const _NavEntry(
          'WORK TRACKING',
          'Tasks',
          AppIcons.tasks,
          AppRoutes.tasks,
        ),
      if (can(AppRoutes.notifications))
        const _NavEntry(
          'WORK TRACKING',
          'Notifications',
          AppIcons.activity,
          AppRoutes.notifications,
        ),
      if (can(AppRoutes.jiraActivity))
        const _NavEntry(
          'WORK TRACKING',
          'Activity feed',
          AppIcons.activity,
          AppRoutes.jiraActivity,
        ),
      if (can(AppRoutes.chat))
        const _NavEntry(
          'AI TOOLS',
          'AI Assistant',
          AppIcons.ai,
          AppRoutes.chat,
        ),
      const _NavEntry(
        'ACCOUNT',
        'Integrations',
        AppIcons.integrations,
        '/settings?tab=integrations',
      ),
      if (can(AppRoutes.roles))
        const _NavEntry(
          'ACCESS CONTROL',
          'Roles & permissions',
          AppIcons.permissions,
          AppRoutes.roles,
        ),
      if (can(AppRoutes.audit))
        const _NavEntry(
          'ACCESS CONTROL',
          'Audit log',
          AppIcons.security,
          AppRoutes.audit,
        ),
      const _NavEntry(
        'ACCOUNT',
        'Settings',
        AppIcons.settings,
        AppRoutes.settings,
      ),
    ];
    final uri = GoRouterState.of(context).uri;
    final mobileDestinations = <WorkspaceMobileDestination>[
      for (final (route, label) in const [
        (AppRoutes.dashboard, 'Home'),
        (AppRoutes.projects, 'Projects'),
        (AppRoutes.tasks, 'Tasks'),
        (AppRoutes.chat, 'Jarvis'),
      ])
        for (final entry in entries.where((item) => item.route == route))
          WorkspaceMobileDestination(
            route: route,
            label: label,
            icon: entry.icon,
            selected: entry.selected(uri),
          ),
    ];
    return Scaffold(
      backgroundColor: theme.scaffoldBackgroundColor,
      resizeToAvoidBottomInset: true,
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final width = constraints.maxWidth;
            final compact = WebWorkspaceMetrics.compact(width);
            final railWidth = WebWorkspaceMetrics.railWidth(width);
            return Column(
              key: const ValueKey('full-viewport-workspace'),
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _WorkspaceHeader(
                  compact: compact,
                  navigationVisible: !compact && _navigationVisible,
                  onToggle: compact
                      ? () => _openMobileNavigation(entries, uri)
                      : () => setState(
                          () => _navigationVisible = !_navigationVisible,
                        ),
                  canOpenProjects: can(AppRoutes.projects),
                ),
                Expanded(
                  child: Flex(
                    direction: compact ? Axis.vertical : Axis.horizontal,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (!compact && _navigationVisible)
                        SizedBox(
                          key: const ValueKey('workspace-navigation'),
                          width: railWidth,
                          child: _WorkspaceNavigation(
                            entries: entries,
                            uri: uri,
                            compact: compact,
                            dark: dark,
                          ),
                        ),
                      Expanded(
                        key: const ValueKey('workspace-content'),
                        child: MediaQuery.removePadding(
                          context: context,
                          removeTop: true,
                          removeBottom: true,
                          child: widget.child,
                        ),
                      ),
                    ],
                  ),
                ),
                if (compact && MediaQuery.viewInsetsOf(context).bottom == 0)
                  WorkspaceMobileNavigation(
                    destinations: mobileDestinations,
                    onNavigate: _navigateIfAllowed,
                    onMore: () => _openMobileNavigation(entries, uri),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _NavEntry {
  final String group, label, route;
  final IconData icon;
  const _NavEntry(this.group, this.label, this.icon, this.route);
  bool selected(Uri uri) {
    if (route.contains('?')) {
      return uri.path == AppRoutes.settings &&
          uri.queryParameters['tab'] == 'integrations';
    }
    if (route == AppRoutes.settings) {
      return uri.path == route && uri.queryParameters['tab'] != 'integrations';
    }
    if (route == AppRoutes.projects && uri.path == '/projects/clients') {
      return false;
    }
    return uri.path == route ||
        (route == AppRoutes.projects && uri.path.startsWith('$route/'));
  }
}

class _WorkspaceNavigation extends StatelessWidget {
  final List<_NavEntry> entries;
  final Uri uri;
  final bool compact, dark;
  const _WorkspaceNavigation({
    required this.entries,
    required this.uri,
    required this.compact,
    required this.dark,
  });
  @override
  Widget build(BuildContext context) {
    Widget item(_NavEntry entry) => _NavigationItem(
      entry: entry,
      selected: entry.selected(uri),
      compact: compact,
    );
    return DecoratedBox(
      decoration: BoxDecoration(
        color: dark ? AppColors.railDark : AppColors.railLight,
        border: Border(
          right: compact
              ? BorderSide.none
              : const BorderSide(color: AppColors.railBorder),
          bottom: compact
              ? const BorderSide(color: AppColors.railBorder)
              : BorderSide.none,
        ),
      ),
      child: compact
          ? ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              itemCount: entries.length,
              separatorBuilder: (_, _) => const SizedBox(width: 5),
              itemBuilder: (_, i) => item(entries[i]),
            )
          : ListView(
              padding: const EdgeInsets.fromLTRB(10, 14, 10, 12),
              children: [
                for (final group in const [
                  'WORKSPACE',
                  'AI TOOLS',
                  'KNOWLEDGE',
                  'WORK TRACKING',
                  'ACCESS CONTROL',
                  'ACCOUNT',
                ])
                  if (entries.any((entry) => entry.group == group)) ...[
                    Padding(
                      padding: const EdgeInsets.fromLTRB(10, 8, 10, 5),
                      child: Text(
                        group,
                        style: const TextStyle(
                          fontSize: 9,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 1.1,
                          color: AppColors.railMuted,
                        ),
                      ),
                    ),
                    for (final entry in entries.where(
                      (entry) => entry.group == group,
                    ))
                      Padding(
                        padding: const EdgeInsets.only(bottom: 4),
                        child: item(entry),
                      ),
                  ],
              ],
            ),
    );
  }
}

class _NavigationItem extends StatelessWidget {
  final _NavEntry entry;
  final bool selected, compact;
  const _NavigationItem({
    required this.entry,
    required this.selected,
    required this.compact,
  });
  @override
  Widget build(BuildContext context) => Semantics(
    selected: selected,
    button: true,
    child: Material(
      color: selected ? AppColors.railSelected : Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(9),
        side: BorderSide(
          color: selected
              ? AppColors.brandBlue.withValues(alpha: .2)
              : Colors.transparent,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () {
          if (!selected) context.go(entry.route);
        },
        hoverColor: AppColors.railHover,
        child: SizedBox(
          height: compact ? 48 : WebWorkspaceMetrics.railItemHeight,
          width: compact ? 126 : null,
          child: Row(
            children: [
              Container(
                width: 3,
                color: selected ? AppColors.brandBlue : Colors.transparent,
              ),
              const SizedBox(width: 7),
              Icon(
                entry.icon,
                size: 18,
                color: selected ? AppColors.railActiveIcon : AppColors.railText,
              ),
              const SizedBox(width: 9),
              Expanded(
                child: Text(
                  entry.label,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: compact ? 11 : 13,
                    fontWeight: FontWeight.w600,
                    color: selected
                        ? AppColors.railActiveText
                        : AppColors.railText,
                  ),
                ),
              ),
              if (!compact && selected)
                const Icon(
                  AppIcons.chevronRight,
                  size: 13,
                  color: AppColors.railMuted,
                ),
              const SizedBox(width: 8),
            ],
          ),
        ),
      ),
    ),
  );
}

class _WorkspaceHeader extends StatelessWidget {
  final bool compact, navigationVisible, canOpenProjects;
  final VoidCallback onToggle;
  const _WorkspaceHeader({
    required this.compact,
    required this.navigationVisible,
    required this.onToggle,
    required this.canOpenProjects,
  });
  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: dark ? AppColors.brandNavy : AppColors.railLight,
        border: const Border(bottom: BorderSide(color: AppColors.railBorder)),
      ),
      child: SizedBox(
        height: compact
            ? WebWorkspaceMetrics.compactHeader
            : WebWorkspaceMetrics.desktopHeader,
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: compact ? 8 : 16),
          child: Row(
            children: [
              if (!compact || MediaQuery.viewInsetsOf(context).bottom > 0)
                IconButton(
                  tooltip: navigationVisible
                      ? 'Hide navigation'
                      : 'Show navigation',
                  onPressed: onToggle,
                  icon: const Icon(
                    AppIcons.menu,
                    size: 20,
                    color: AppColors.brandIce,
                  ),
                ),
              InkWell(
                onTap: () => context.go(AppRoutes.dashboard),
                borderRadius: BorderRadius.circular(12),
                child: LogoMark(size: compact ? 30 : 40),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: ValueListenableBuilder<UserModel?>(
                  valueListenable: CurrentUserService.instance.userNotifier,
                  builder: (context, user, _) {
                    final company = user?.companyName?.trim();
                    return Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'SynTrace',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: AppColors.brandIce,
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        Text(
                          company != null && company.isNotEmpty
                              ? company
                              : 'Company workspace',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: AppColors.railMuted,
                            fontSize: 10,
                          ),
                        ),
                      ],
                    );
                  },
                ),
              ),
              if (!compact && canOpenProjects)
                if (MediaQuery.sizeOf(context).width >= 1050)
                  OutlinedButton.icon(
                    onPressed: () => context.go(AppRoutes.projects),
                    icon: const Icon(AppIcons.search, size: 18),
                    label: const Text('Find a project'),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: AppColors.brandIce,
                      side: const BorderSide(color: AppColors.railBorder),
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      minimumSize: const Size(208, 40),
                      alignment: Alignment.centerLeft,
                    ),
                  )
                else
                  IconButton(
                    tooltip: 'Open projects',
                    onPressed: () => context.go(AppRoutes.projects),
                    icon: const Icon(
                      AppIcons.search,
                      color: AppColors.brandIce,
                      size: 20,
                    ),
                  ),
              IconButton(
                tooltip: 'Switch theme',
                onPressed: () => ThemeController.toggleTheme(),
                icon: Icon(
                  dark ? AppIcons.sun : AppIcons.moon,
                  color: AppColors.brandIce,
                  size: 20,
                ),
              ),
              ValueListenableBuilder<UserModel?>(
                valueListenable: CurrentUserService.instance.userNotifier,
                builder: (context, user, _) => UserAvatar(
                  user: user,
                  size: compact ? 32 : 40,
                  backgroundColor: AppColors.profileSurface,
                  onTap: () => context.go(AppRoutes.profile),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
