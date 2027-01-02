import 'directory_search.dart';
import 'package:flutter/services.dart';
import 'package:syntrace/core/theme/app_theme_extension.dart';
import 'package:syntrace/shared/widgets/web_icon.dart';
import 'package:material_ui/material_ui.dart';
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
  final _active = DirectoryBus();
  final _focus = FocusNode(debugLabel: 'Workspace search');

  @override
  void dispose() {
    _active.dispose();
    _focus.dispose();
    super.dispose();
  }

  Future<void> _openMobileNavigation(List<_NavEntry> entries, Uri uri) async {
    String query = '';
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
          leading: WebIcon(entry.icon, size: 19),
          title: Text(entry.label, style: TextStyle(
            fontSize: 14,
            fontWeight: entry.selected(uri) ? FontWeight.w700 : FontWeight.w500,
          )),
          trailing: entry.selected(uri)
              ? const WebIcon(Icons.check, size: 16)
              : null,
          onTap: () => Navigator.of(sheetContext).pop(entry.route),
        );
        final bottom = MediaQuery.viewInsetsOf(sheetContext).bottom;
        return Padding(
          padding: EdgeInsets.only(bottom: bottom),
          child: FractionallySizedBox(
            heightFactor: bottom > 0 ? 1 : .88,
            child: SafeArea(
              top: false,
              child: StatefulBuilder(
                builder: (context, update) {
                  final visible = entries.where((entry) =>
                      entry.label.toLowerCase().contains(query) ||
                      entry.group.toLowerCase().contains(query)).toList();
                  return CustomScrollView(
                    keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                    slivers: [
                      SliverToBoxAdapter(
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(16, 0, 8, 10),
                          child: Row(
                            children: [
                              Expanded(
                                child: TextField(
                                  textInputAction: TextInputAction.search,
                                  decoration: const InputDecoration(
                                    hintText: 'Navigate workspace',
                                    prefixIcon: WebIcon(Icons.search, size: 18),
                                    isDense: true,
                                  ),
                                  onChanged: (value) => update(
                                    () => query = value.trim().toLowerCase(),
                                  ),
                                ),
                              ),
                              IconButton(
                                tooltip: 'Close navigation',
                                onPressed: () => Navigator.pop(sheetContext),
                                icon: const WebIcon(Icons.close),
                              ),
                            ],
                          ),
                        ),
                      ),
                      SliverPadding(
                        padding: const EdgeInsets.fromLTRB(10, 0, 10, 16),
                        sliver: SliverList.list(
                          children: [
                            if (visible.isEmpty)
                              const Padding(
                                padding: EdgeInsets.all(20),
                                child: Text('No matching pages'),
                              ),
                            for (final group in const [
                              'WORKSPACE', 'AI TOOLS', 'MANAGE', 'ACCOUNT',
                            ])
                              if (visible.any((entry) => entry.group == group)) ...[
                                Padding(
                                  padding: const EdgeInsets.fromLTRB(10, 12, 10, 5),
                                  child: Text(group, style: TextStyle(
                                    fontSize: 10, letterSpacing: 1.2,
                                    fontWeight: FontWeight.w700,
                                    color: colors.onSurfaceVariant,
                                  )),
                                ),
                                for (final entry in visible)
                                  if (entry.group == group) tile(entry),
                              ],
                          ],
                        ),
                      ),
                    ],
                  );
                },
              ),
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
          'WORKSPACE',
          'Team',
          AppIcons.employees,
          AppRoutes.employees,
        ),
      if (ProjectKnowledgePolicy.canOpenLibrary(
        permissions.allows,
        permissions.isCompanyManager,
      ))
        const _NavEntry(
          'WORKSPACE',
          'Knowledge sources',
          AppIcons.repository,
          AppRoutes.knowledgeLibrary,
        ),
      if (can(AppRoutes.meetings))
        const _NavEntry(
          'WORKSPACE',
          'Meeting notes',
          Icons.event_note_outlined,
          AppRoutes.meetings,
        ),
      if (can(AppRoutes.graph))
        const _NavEntry(
          'WORKSPACE',
          'Knowledge Graph',
          AppIcons.graph,
          AppRoutes.graph,
        ),
      if (can(AppRoutes.notifications))
        const _NavEntry(
          'WORKSPACE',
          'Notifications',
          AppIcons.notifications,
          AppRoutes.notifications,
        ),
      if (can(AppRoutes.tasks))
        const _NavEntry(
          'WORKSPACE',
          'Tasks & bugs',
          AppIcons.tasks,
          AppRoutes.tasks,
        ),
      if (can(AppRoutes.traceability))
        const _NavEntry(
          'WORKSPACE',
          'Traceability',
          Icons.link,
          AppRoutes.traceability,
        ),
      if (can(AppRoutes.jiraActivity))
        const _NavEntry(
          'WORKSPACE',
          'Activity feed',
          AppIcons.activity,
          AppRoutes.jiraActivity,
        ),
      if (can(AppRoutes.jiraWrite))
        const _NavEntry(
          'AI TOOLS',
          'Jira Write',
          AppIcons.integrations,
          AppRoutes.jiraWrite,
        ),
      if (can(AppRoutes.meetingAi))
        const _NavEntry(
          'AI TOOLS',
          'Meeting AI',
          AppIcons.meetings,
          AppRoutes.meetingAi,
        ),
      if (can(AppRoutes.liveMeetings))
        const _NavEntry(
          'AI TOOLS',
          'Live meetings',
          AppIcons.meetings,
          AppRoutes.liveMeetings,
        ),
      if (can(AppRoutes.chat))
        const _NavEntry('AI TOOLS', 'Jarvis', AppIcons.chat, AppRoutes.chat),
      if ([
        'Jira.Read',
        'Jira.Sync',
        'Jira.ManageCompanyConnection',
        'Jira.ConnectPersonal',
        'GitHub.ReadActivity',
        'GitHub.ManageCompanyConnection',
        'GitHub.ConnectPersonal',
      ].any(permissions.allows))
        const _NavEntry(
          'MANAGE',
          'Integrations',
          AppIcons.integrations,
          '/settings?tab=integrations',
        ),
      if (can(AppRoutes.roles))
        const _NavEntry(
          'MANAGE',
          'Roles & permissions',
          AppIcons.permissions,
          AppRoutes.roles,
        ),
      if (can(AppRoutes.audit))
        const _NavEntry(
          'MANAGE',
          'Audit log',
          AppIcons.security,
          AppRoutes.audit,
        ),
      const _NavEntry(
        'ACCOUNT',
        'My profile',
        AppIcons.profile,
        AppRoutes.profile,
      ),
      const _NavEntry(
        'ACCOUNT',
        'Settings',
        AppIcons.settings,
        AppRoutes.settings,
      ),
    ];
    final uri = GoRouterState.of(context).uri;
    // Read the insets before Scaffold removes them from its resized body.
    final keyboardOpen = MediaQuery.viewInsetsOf(context).bottom > 0;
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
            final content = Column(
              key: const ValueKey('full-viewport-workspace'),
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ValueListenableBuilder<DirectoryTarget?>(
                  valueListenable: _active,
                  builder: (context, target, _) => _WorkspaceHeader(
                    target: target,
                    searchFocus: _focus,
                    compact: compact,
                    navigationVisible: !compact && _navigationVisible,
                    onToggle: compact
                        ? () => _openMobileNavigation(entries, uri)
                        : () => setState(
                            () => _navigationVisible = !_navigationVisible,
                          ),
                    canOpenProjects: can(AppRoutes.projects),
                    canOpenNotifications: can(AppRoutes.notifications),
                  ),
                ),
                Expanded(
                  child: Flex(
                    direction: compact ? Axis.vertical : Axis.horizontal,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (!compact)
                        AnimatedContainer(
                          key: const ValueKey('workspace-navigation'),
                          duration: MediaQuery.disableAnimationsOf(context)
                              ? Duration.zero
                              : const Duration(milliseconds: 175),
                          curve: Curves.easeInOutCubic,
                          width: _navigationVisible ? railWidth : 0,
                          clipBehavior: Clip.hardEdge,
                          decoration: const BoxDecoration(),
                          child: ExcludeFocus(
                            excluding: !_navigationVisible,
                            child: ExcludeSemantics(
                              excluding: !_navigationVisible,
                              child: IgnorePointer(
                                ignoring: !_navigationVisible,
                                child: OverflowBox(
                                  alignment: Alignment.topLeft,
                                  minWidth: railWidth,
                                  maxWidth: railWidth,
                                  child: ColoredBox(
                                    color: AppColors.railLight,
                                    child: Column(
                                      children: [
                                        Expanded(child: _WorkspaceNavigation(
                                          entries: entries,
                                          uri: uri,
                                          compact: false,
                                          dark: true,
                                        )),
                                        if (constraints.maxHeight >= 630 &&
                                            can(AppRoutes.chat) &&
                                            uri.path != AppRoutes.chat)
                                          _JarvisDock(
                                            onTap: () => _navigateIfAllowed(AppRoutes.chat),
                                          ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      Expanded(
                        key: const ValueKey('workspace-content'),
                        child: MediaQuery.removePadding(
                          context: context,
                          removeTop: true,
                          removeBottom: true,
                          child: DirectoryScope(
                            active: _active,
                            inline: compact,
                            child: widget.child,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                if (compact && !keyboardOpen && constraints.maxHeight >= 380)
                  WorkspaceMobileNavigation(
                    destinations: mobileDestinations,
                    onNavigate: _navigateIfAllowed,
                    onMore: () => _openMobileNavigation(entries, uri),
                  ),
              ],
            );
            return Padding(
              padding: EdgeInsets.all(WebWorkspaceMetrics.framePadding(width)),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  border: compact
                      ? null
                      : Border.all(color: AppColors.railBorder),
                  borderRadius: BorderRadius.circular(
                    compact ? 0 : WebWorkspaceMetrics.frameRadius,
                  ),
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(
                    compact ? 0 : WebWorkspaceMetrics.frameRadius,
                  ),
                  child: CallbackShortcuts(
                    bindings: {
                      if (!compact) ...{
                        const SingleActivator(LogicalKeyboardKey.keyK, control: true): () => _focus.requestFocus(),
                        const SingleActivator(LogicalKeyboardKey.keyK, meta: true): () => _focus.requestFocus(),
                      },
                    },
                    child: content,
                  ),
                ),
              ),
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
    if (route == AppRoutes.profile && uri.path == AppRoutes.settings) {
      return uri.queryParameters['tab'] == 'profile';
    }
    if (route == AppRoutes.settings) {
      return uri.path == route &&
          !const [
            'integrations',
            'profile',
          ].contains(uri.queryParameters['tab']);
    }
    if (route == AppRoutes.projects &&
        (uri.path == '/projects/clients' ||
            uri.path.endsWith('/live-meetings'))) {
      return false;
    }
    if (route == AppRoutes.liveMeetings && uri.path.endsWith('/live-meetings')) {
      return true;
    }
    if (route == AppRoutes.traceability && uri.path.startsWith('$route/')) {
      return true;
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
        color: dark ? AppColors.railLight : context.appColors.surface,
        border: Border(
          right: compact
              ? BorderSide.none
              : BorderSide(
                  color: dark ? AppColors.railBorder : context.appColors.border,
                ),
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
                  'MANAGE',
                  'ACCOUNT',
                ])
                  if (entries.any((entry) => entry.group == group)) ...[
                    Padding(
                      padding: const EdgeInsets.fromLTRB(10, 8, 10, 5),
                      child: Text(
                        group,
                        style: TextStyle(
                          fontSize: 9,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 1.1,
                          color: dark
                              ? AppColors.railMuted
                              : context.appColors.textSecondary,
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
  Widget build(BuildContext context) {
    const accent = AppColors.railActiveIcon;
    const muted = AppColors.railText;
    return Semantics(
      selected: selected,
      button: true,
      child: Material(
        color: selected
            ? AppColors.railSelected
            : Colors.transparent,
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
            height: compact
                ? 48
                : (MediaQuery.textScalerOf(context).scale(13) * 2 + 10)
                      .clamp(
                        WebWorkspaceMetrics.railItemHeight,
                        double.infinity,
                      )
                      .toDouble(),
            width: compact ? 126 : null,
            child: Row(
              children: [
                Container(
                  width: 3,
                  color: selected ? accent : Colors.transparent,
                ),
                const SizedBox(width: 7),
                WebIcon(entry.icon, size: 18, color: selected ? accent : muted),
                const SizedBox(width: 9),
                Expanded(
                  child: Text(
                    entry.label,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: compact ? 11 : 12,
                      fontWeight: FontWeight.w600,
                      color: selected
                          ? AppColors.railActiveText
                          : muted,
                    ),
                  ),
                ),
                if (!compact && selected)
                  WebIcon(AppIcons.forward, size: 13, color: muted),
                const SizedBox(width: 8),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _WorkspaceHeader extends StatelessWidget {
  final bool compact, navigationVisible, canOpenProjects, canOpenNotifications;
  final VoidCallback onToggle;
  final DirectoryTarget? target;
  final FocusNode searchFocus;
  const _WorkspaceHeader({
    required this.compact,
    required this.navigationVisible,
    required this.onToggle,
    required this.searchFocus,
    required this.target,
    required this.canOpenProjects,
    required this.canOpenNotifications,
  });

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    const foreground = AppColors.brandIce;
    const muted = Color(0xFFB6CDE5);
    const border = Color(0x384D87AF);
    const controlFill = Color(0xFF132D4D);
    final showSearch = canOpenProjects || target != null;
    final duration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 175);
    final search = TextField(
      key: ObjectKey(target),
      controller: target?.controller,
      onChanged: target?.onChanged,
      focusNode: searchFocus,
      cursorColor: AppColors.brandBlue,
      maxLength: 200,
      textInputAction: TextInputAction.search,
      style: TextStyle(color: foreground, fontSize: 13),
      decoration: InputDecoration(
        isDense: true,
        filled: true,
        fillColor: controlFill,
        hintText: target?.hint ?? 'Find a project…',
        suffixIcon: target == null
            ? const Center(widthFactor: 1, child: Text('Ctrl K   ',
                style: TextStyle(color: muted, fontSize: 11)))
            : ValueListenableBuilder<TextEditingValue>(
                valueListenable: target!.controller,
                builder: (_, value, _) => value.text.isEmpty
                    ? const SizedBox.shrink()
                    : IconButton(
                        tooltip: 'Clear search',
                        onPressed: () {
                          target!.controller.clear();
                          target!.onChanged('');
                        },
                        icon: const Icon(Icons.close, size: 17, color: muted),
                      ),
              ),
        suffixIconConstraints: const BoxConstraints(maxWidth: 65, maxHeight: 40),
        hintStyle: TextStyle(color: muted, fontSize: 13),
        prefixIcon: WebIcon(AppIcons.search, size: 17, color: muted),
        prefixIconConstraints: const BoxConstraints(
          minWidth: 40,
          minHeight: 40,
        ),
        counterText: '',
        contentPadding: const EdgeInsets.symmetric(
          vertical: 10,
          horizontal: 12,
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(9),
          borderSide: BorderSide(color: border),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(9),
          borderSide: BorderSide(color: border),
        ),
      ),
      onSubmitted: (value) {
        if (target != null) {
          searchFocus.unfocus();
          return;
        }
        if (!canOpenProjects) return;
        context.go(AppRoutes.projects, extra: value.trim());
      },
    );

    Widget control({
      required String label,
      required IconData icon,
      required VoidCallback onTap,
      bool animated = false,
    }) {
      return IconButton(
        tooltip: label,
        onPressed: onTap,
        style: IconButton.styleFrom(
          backgroundColor: icon == AppIcons.notifications ? Colors.white : controlFill,
          side: BorderSide(color: border),
          foregroundColor: foreground,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
        icon: animated
            ? AnimatedRotation(
                turns: navigationVisible ? 0 : .5,
                duration: duration,
                curve: Curves.easeInOut,
                child: WebIcon(icon, size: 19, color: icon == AppIcons.notifications
                ? AppColors.railLight : foreground),
              )
            : WebIcon(icon, size: 19, color: icon == AppIcons.notifications
                ? AppColors.railLight : foreground),
      );
    }

    return DecoratedBox(
      decoration: BoxDecoration(
        color: AppColors.railLight,
        border: Border(bottom: BorderSide(color: border)),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final separateSearch =
              !compact && constraints.maxWidth < 1100 && showSearch;
          return Padding(
            padding: EdgeInsets.fromLTRB(
              compact ? 8 : 12,
              5,
              compact ? 8 : 12,
              separateSearch ? 10 : 5,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    control(
                      label: navigationVisible
                          ? 'Hide navigation'
                          : 'Show navigation',
                      icon: AppIcons.menu,
                      onTap: onToggle,
                      animated: !compact,
                    ),
                    InkWell(
                      onTap: () => context.go(AppRoutes.dashboard),
                      borderRadius: BorderRadius.circular(12),
                      child: LogoMark(size: compact ? 32 : 38),
                    ),
                    const SizedBox(width: 5),
                    if (!compact || constraints.maxWidth >= 340)
                      ConstrainedBox(
                        constraints: BoxConstraints(
                          maxWidth: compact
                              ? (constraints.maxWidth * .22)
                                    .clamp(55.0, 103.0)
                                    .toDouble()
                              : 145,
                        ),
                        child: Container(
                          padding: EdgeInsets.all(compact ? 4 : 6),
                          decoration: BoxDecoration(
                            color: controlFill,
                            border: Border.all(color: border),
                            borderRadius: BorderRadius.circular(11),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (!compact) ...[
                                Container(
                                  width: 30,
                                  height: 30,
                                  alignment: Alignment.center,
                                  decoration: BoxDecoration(
                                    gradient: const LinearGradient(
                                      colors: [
                                        AppColors.brandBlue,
                                        AppColors.brandMint,
                                      ],
                                    ),
                                    borderRadius: BorderRadius.circular(9),
                                  ),
                                  child: const Text(
                                    'S',
                                    style: TextStyle(
                                      color: AppColors.brandNavy,
                                      fontWeight: FontWeight.w800,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 7),
                              ],
                              Flexible(
                                child: Text(
                                  'SynTrace',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: foreground,
                                    fontSize: 13,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    const Spacer(),
                    if (!compact && !separateSearch && showSearch)
                      SizedBox(width: 280, child: search),
                    if (!compact && !separateSearch && showSearch)
                      const Spacer(),
                    if (canOpenNotifications) ...[
                      control(
                        label: 'Notifications',
                        icon: AppIcons.notifications,
                        onTap: () => context.go(AppRoutes.notifications),
                      ),
                      SizedBox(width: compact ? 2 : 6),
                    ],
                    control(
                      label: 'Switch theme',
                      icon: dark ? AppIcons.sun : AppIcons.moon,
                      onTap: ThemeController.toggleTheme,
                    ),
                    const SizedBox(width: 5),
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
                if (separateSearch) ...[const SizedBox(height: 7), search],
              ],
            ),
          );
        },
      ),
    );
  }
}


class _JarvisDock extends StatelessWidget {
  const _JarvisDock({required this.onTap});
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(10, 8, 10, 12),
    child: Material(
      color: const Color(0xFF132E50),
      shape: RoundedRectangleBorder(
        side: const BorderSide(color: AppColors.railBorder),
        borderRadius: BorderRadius.circular(14),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        hoverColor: AppColors.railSelected,
        child: Row(
          children: [
            const SizedBox(width: 6),
            Image.asset('assets/icons/jarvis-approved.webp',
              width: 58, height: 66, cacheWidth: 160,
              excludeFromSemantics: true,
              errorBuilder: (_, _, _) => const Icon(Icons.auto_awesome,
                color: AppColors.brandBlue, size: 35)),
            const SizedBox(width: 6),
            const Expanded(child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('JARVIS', style: TextStyle(color: Colors.white,
                  fontWeight: FontWeight.w800, letterSpacing: 1.4, fontSize: 12)),
                Text('AI companion', style: TextStyle(
                  color: AppColors.railText, fontSize: 11)),
              ],
            )),
            const Icon(Icons.arrow_outward_rounded,
              size: 15, color: AppColors.brandBlue),
            const SizedBox(width: 8),
          ],
        ),
      ),
    ),
  );
}
