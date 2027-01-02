import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';
import 'package:syntrace/core/models/user_model.dart';
import 'package:syntrace/core/router/routes.dart';
import 'package:syntrace/features/projects/data/knowledge/project_knowledge_policy.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:syntrace/core/permissions/permission_cubit.dart';
import 'package:syntrace/core/permissions/permission_route_policy.dart';
import 'package:syntrace/core/services/current_user_service.dart';
import 'package:syntrace/core/theme/app_icons.dart';
import 'package:syntrace/core/theme/app_spacing.dart';
import 'package:syntrace/core/theme/app_theme_extension.dart';
import 'package:syntrace/features/workspace/presentation/widgets/workspace_menu_item.dart';
import 'package:syntrace/features/workspace/presentation/widgets/workspace_menu_section.dart';
import 'package:syntrace/shared/widgets/design_system/app_card.dart';
import 'package:syntrace/shared/widgets/layouts/app_page_scaffold.dart';
import 'package:syntrace/shared/widgets/user_avatar.dart';

class WorkspaceScreen extends StatelessWidget {
  const WorkspaceScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<UserModel?>(
      valueListenable: CurrentUserService.instance.userNotifier,
      builder: (context, user, _) {
        final permissions = context.watch<PermissionCubit>().state;
        final isAdmin = permissions.isCompanyManager;

        return AppPageScaffold(
          title: 'More',
          subtitle: 'Your team, tools and account settings',
          scrollable: true,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (user != null) ...[
                _WorkspaceIdentity(user: user),
                const SizedBox(height: AppSpacing.sectionGap),
              ],

              WorkspaceMenuSection(
                title: 'Collaboration',
                children: [
                  if (PermissionRoutePolicy.canOpen(
                    AppRoutes.employees,
                    permissions.allows,
                  ))
                    WorkspaceMenuItem(
                      icon: AppIcons.employees,
                      title: 'Team members',
                      subtitle: isAdmin
                          ? 'Add and manage team members'
                          : 'View your team',
                      onTap: () => context.push(AppRoutes.employees),
                    ),
                  if (PermissionRoutePolicy.canOpen(
                    AppRoutes.tasks,
                    permissions.allows,
                  ))
                    WorkspaceMenuItem(
                      icon: AppIcons.tasks,
                      title: 'Tasks',
                      subtitle: 'Track assigned work',
                      onTap: () => context.push(AppRoutes.tasks),
                    ),
                  if (PermissionRoutePolicy.canOpen(
                    AppRoutes.meetings,
                    permissions.allows,
                  ))
                    WorkspaceMenuItem(
                      icon: AppIcons.meetings,
                      title: 'Meetings',
                      subtitle: 'Decisions and meeting notes',
                      onTap: () => context.push(AppRoutes.meetings),
                    ),
                ],
              ),

              const SizedBox(height: AppSpacing.sectionGap),

              WorkspaceMenuSection(
                title: 'Workspace management',
                children: [
                  if (PermissionRoutePolicy.canOpen(
                    AppRoutes.roles,
                    permissions.allows,
                  ))
                    WorkspaceMenuItem(
                      icon: AppIcons.permissions,
                      title: 'Roles & permissions',
                      subtitle: 'Manage workspace access',
                      onTap: () => context.push(AppRoutes.roles),
                    ),
                  if (ProjectKnowledgePolicy.canOpenLibrary(
                    permissions.allows,
                    permissions.isCompanyManager,
                  ))
                    WorkspaceMenuItem(
                      icon: Icons.folder_open_outlined,
                      title: 'Knowledge library',
                      subtitle: 'Manage client documents and requirements',
                      onTap: () => context.push(AppRoutes.knowledgeLibrary),
                    ),
                  if (permissions.allows('Audit.Read'))
                    WorkspaceMenuItem(
                      icon: Icons.history_rounded,
                      title: 'Audit logs',
                      subtitle: 'Review workspace activity and access changes',
                      onTap: () => context.push(AppRoutes.audit),
                    ),
                  WorkspaceMenuItem(
                    icon: AppIcons.settings,
                    title: 'Settings',
                    subtitle: 'Manage your preferences',
                    onTap: () => context.push(AppRoutes.settings),
                  ),
                ],
              ),

              const SizedBox(height: AppSpacing.xxxl),
            ],
          ),
        );
      },
    );
  }
}

class _WorkspaceIdentity extends StatelessWidget {
  final UserModel user;

  const _WorkspaceIdentity({required this.user});

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;

    return AppCard(
      onTap: () => context.push(AppRoutes.profile),
      child: Row(
        children: [
          UserAvatar(user: user, size: 46),

          const SizedBox(width: AppSpacing.md),

          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(user.name, style: context.appText.titleMedium),
                if (user.companyName?.trim().isNotEmpty ?? false) ...[
                  const SizedBox(height: AppSpacing.xs),
                  Text(
                    user.companyName!,
                    style: context.appText.bodySmall?.copyWith(
                      color: colors.textSecondary,
                    ),
                  ),
                ],
                const SizedBox(height: AppSpacing.xs),
                Text(
                  user.email,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: context.appText.bodySmall?.copyWith(
                    color: colors.textSecondary,
                  ),
                ),
              ],
            ),
          ),

          const Icon(AppIcons.chevronRight, size: 18),
        ],
      ),
    );
  }
}
