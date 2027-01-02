import 'package:material_ui/material_ui.dart';
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:syntrace/core/router/routes.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:syntrace/core/permissions/permission_cubit.dart';
import 'package:syntrace/core/permissions/permission_route_policy.dart';
import 'package:syntrace/shared/widgets/logo_mark.dart';
import 'package:syntrace/shared/widgets/side_bar_item.dart';

class AppSidebar extends StatefulWidget {
  const AppSidebar({super.key});

  @override
  State<AppSidebar> createState() => _AppSidebarState();
}

class _AppSidebarState extends State<AppSidebar> {
  bool _isCollapsed = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final permissions = context.watch<PermissionCubit>().state;

    return AnimatedContainer(
      duration: const Duration(milliseconds: 250),
      curve: Curves.easeInOut,
      width: _isCollapsed ? 72 : 200,
      color: theme.scaffoldBackgroundColor,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 12),
            child: Row(
              mainAxisAlignment: _isCollapsed
                  ? MainAxisAlignment.center
                  : MainAxisAlignment.start,
              children: [
                const LogoMark(),
                if (!_isCollapsed) ...[
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'SynTrace',
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: theme.colorScheme.onSurface,
                        fontWeight: FontWeight.bold,
                        fontSize: 16,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),

          Expanded(
            child: ListView(
              padding: const EdgeInsets.symmetric(vertical: 8),
              children: [
                SidebarItem(
                  icon: Icons.dashboard_outlined,
                  label: 'Dashboard',
                  route: AppRoutes.dashboard,
                  isCollapsed: _isCollapsed,
                ),
                if (PermissionRoutePolicy.canOpen(
                  AppRoutes.chat,
                  permissions.allows,
                ))
                  SidebarItem(
                    icon: CupertinoIcons.chat_bubble,
                    label: 'AI Chat',
                    route: AppRoutes.chat,
                    isCollapsed: _isCollapsed,
                  ),
                SidebarItem(
                  icon: Icons.hub_outlined,
                  label: 'Knowledge Graph',
                  route: AppRoutes.graph,
                  isCollapsed: _isCollapsed,
                ),
                if (PermissionRoutePolicy.canOpen(
                  AppRoutes.projects,
                  permissions.allows,
                ))
                  SidebarItem(
                    icon: Icons.folder_outlined,
                    label: 'Projects',
                    route: AppRoutes.projects,
                    isCollapsed: _isCollapsed,
                  ),
                if (PermissionRoutePolicy.canOpen(
                  AppRoutes.tasks,
                  permissions.allows,
                ))
                  SidebarItem(
                    icon: Icons.task_alt,
                    label: 'Tasks',
                    route: AppRoutes.tasks,
                    isCollapsed: _isCollapsed,
                  ),
                if (PermissionRoutePolicy.canOpen(
                  AppRoutes.jiraActivity,
                  permissions.allows,
                ))
                  SidebarItem(
                    icon: Icons.notifications_active_outlined,
                    label: 'Activity Feed',
                    route: AppRoutes.jiraActivity,
                    isCollapsed: _isCollapsed,
                  ),
                if (PermissionRoutePolicy.canOpen(
                  AppRoutes.meetings,
                  permissions.allows,
                ))
                  SidebarItem(
                    icon: Icons.task_alt,
                    label: 'Meetings',
                    route: AppRoutes.meetings,
                    isCollapsed: _isCollapsed,
                  ),
                SidebarItem(
                  icon: Icons.grid_view_rounded,
                  label: 'Workspace',
                  route: AppRoutes.workspace,
                  isCollapsed: _isCollapsed,
                ),
                SidebarItem(
                  icon: CupertinoIcons.settings,
                  label: 'Settings',
                  route: AppRoutes.settings,
                  isCollapsed: _isCollapsed,
                ),
              ],
            ),
          ),

          Padding(
            padding: const EdgeInsets.all(12),
            child: IconButton(
              onPressed: () => setState(() => _isCollapsed = !_isCollapsed),
              icon: Icon(
                _isCollapsed ? Icons.chevron_right : Icons.chevron_left,
                color: theme.colorScheme.onSurfaceVariant,
              ),
              tooltip: _isCollapsed ? 'Expand' : 'Collapse',
            ),
          ),
        ],
      ),
    );
  }
}
