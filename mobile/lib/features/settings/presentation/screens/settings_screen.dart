import 'package:syntrace/shared/widgets/design_system/workspace_motion.dart';
import 'package:syntrace/shared/widgets/web_icon.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';

import 'package:syntrace/core/models/user_model.dart';
import 'package:syntrace/core/permissions/permission_cubit.dart';
import 'package:syntrace/core/permissions/permission_route_gate.dart';
import 'package:syntrace/features/notifications/presentation/screens/notification_preferences_view.dart';
import 'package:syntrace/core/router/routes.dart';
import 'package:syntrace/core/services/current_user_service.dart';
import 'package:syntrace/core/theme/app_icons.dart';
import 'package:syntrace/core/theme/app_radius.dart';
import 'package:syntrace/core/theme/app_spacing.dart';
import 'package:syntrace/core/theme/app_theme_extension.dart';

import 'package:syntrace/features/employees/presentation/cubit/employees_cubit.dart';
import 'package:syntrace/features/settings/presentation/cubit/jira/jira_cubit.dart';
import 'package:syntrace/features/settings/presentation/cubit/github/github_cubit.dart';
import 'package:syntrace/features/settings/presentation/cubit/settings_cubit.dart';
import 'package:syntrace/features/settings/presentation/cubit/settings_state.dart';
import 'package:syntrace/features/settings/presentation/widgets/integrations_tab.dart';
import 'package:syntrace/features/settings/presentation/widgets/tabs/appearance_tab.dart';
import 'package:syntrace/features/settings/presentation/widgets/tabs/organization_tab.dart';
import 'package:syntrace/features/settings/presentation/widgets/tabs/profile_tab.dart';
import 'package:syntrace/shared/widgets/layouts/app_page_scaffold.dart';

enum _SettingsSection {
  profile,
  appearance,
  integrations,
  notifications,
  security,
  organization,
}

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({
    super.key,
    this.openIntegrations = false,
    this.openProfile = false,
  });

  final bool openIntegrations;
  final bool openProfile;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  _SettingsSection _selectedSection = _SettingsSection.profile;

  List<_SettingsTabData> _tabs(bool isCompanyAdmin) {
    return [
      const _SettingsTabData(
        section: _SettingsSection.profile,
        icon: AppIcons.profile,
        label: 'Profile',
      ),
      const _SettingsTabData(
        section: _SettingsSection.appearance,
        icon: AppIcons.sun,
        label: 'Appearance',
      ),

      const _SettingsTabData(
        section: _SettingsSection.notifications,
        icon: AppIcons.notifications,
        label: 'Notifications',
      ),
      const _SettingsTabData(
        section: _SettingsSection.security,
        icon: AppIcons.security,
        label: 'Security',
      ),
      if (isCompanyAdmin)
        const _SettingsTabData(
          section: _SettingsSection.organization,
          icon: AppIcons.organization,
          label: 'Organization',
        ),
    ];
  }

  @override
  void initState() {
    super.initState();
    if (widget.openIntegrations) {
      _selectedSection = _SettingsSection.integrations;
    }

    context.read<JiraCubit>().loadIntegrations();
    context.read<GitHubCubit>().loadIntegrations();
    context.read<SettingsCubit>().loadProfile();
  }

  @override
  Widget build(BuildContext context) {
    final access = context.watch<PermissionCubit>().state;
    return BlocListener<SettingsCubit, SettingsState>(
      listener: (context, state) {
        if (state is SettingsLoggedOut) {
          context.go(AppRoutes.login);
        }
      },
      child: ValueListenableBuilder<UserModel?>(
        valueListenable: CurrentUserService.instance.userNotifier,
        builder: (context, user, _) {
          if (widget.openIntegrations) {
            return const AppPageScaffold(
              title: 'Integrations',
              subtitle: 'Manage personal and organization connections',
              maxContentWidth: 1080,
              scrollable: true,
              child: IntegrationsTab(embedded: true),
            );
          }
          if (widget.openProfile) {
            return const AppPageScaffold(
              title: 'My profile',
              subtitle: 'Manage your personal account',
              maxContentWidth: 1120,
              scrollable: true,
              child: ProfileTab(embedded: true),
            );
          }
          final tabs = _tabs(access.isCompanyManager);

          final selected = tabs.any((tab) => tab.section == _selectedSection)
              ? _selectedSection
              : _SettingsSection.profile;

          return AppPageScaffold(
            title: 'Settings',
            subtitle: 'Manage your account and workspace',
            maxContentWidth: 1120,
            scrollable: true,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _SettingsTabs(
                  tabs: tabs,
                  selected: selected,
                  onSelected: (section) {
                    setState(() {
                      _selectedSection = section;
                    });
                  },
                ),

                const SizedBox(height: 8),

                WorkspaceArrival(
                  key: ValueKey(selected),
                  child: _buildContent(selected),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _buildContent(_SettingsSection section) {
    switch (section) {
      case _SettingsSection.profile:
        return const ProfileTab(embedded: true);

      case _SettingsSection.appearance:
        return const AppearanceTab(embedded: true);

      case _SettingsSection.integrations:
        return const IntegrationsTab(embedded: true);

      case _SettingsSection.notifications:
        return PermissionRouteGate(
          path: AppRoutes.notifications,
          builder: (context) =>
              const NotificationPreferencesView(embedded: true),
        );

      case _SettingsSection.security:
        return const _SecurityOverview();

      case _SettingsSection.organization:
        return BlocProvider(
          create: (context) => EmployeesCubit()..loadEmployees(),
          child: const OrganizationTab(embedded: true),
        );
    }
  }
}

class _SettingsTabs extends StatelessWidget {
  final List<_SettingsTabData> tabs;
  final _SettingsSection selected;
  final ValueChanged<_SettingsSection> onSelected;

  const _SettingsTabs({
    required this.tabs,
    required this.selected,
    required this.onSelected,
  });

  @override
  Widget build(BuildContext context) {
    final buttons = [
      for (final tab in tabs)
        _SettingsTabButton(
          tab: tab,
          selected: selected == tab.section,
          onTap: () => onSelected(tab.section),
        ),
    ];
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth >= 680 &&
            MediaQuery.textScalerOf(context).scale(14) <= 18) {
          return Container(
            padding: const EdgeInsets.all(4),
            decoration: BoxDecoration(
              color: context.appColors.surface,
              border: Border.all(color: context.appColors.borderStrong),
              borderRadius: BorderRadius.circular(14),
            ),
            child: Wrap(
              spacing: AppSpacing.xs,
              runSpacing: AppSpacing.xs,
              children: buttons,
            ),
          );
        }
        return InputDecorator(
          decoration: const InputDecoration(
            labelText: 'Settings section',
            isDense: true,
          ),
          child: DropdownButtonHideUnderline(
            child: DropdownButton<_SettingsSection>(
              value: selected,
              isExpanded: true,
              isDense: true,
              onChanged: (section) {
                if (section != null) onSelected(section);
              },
              items: [
                for (final tab in tabs)
                  DropdownMenuItem(
                    value: tab.section,
                    child: Row(
                      children: [
                        WebIcon(tab.icon, size: 18),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            tab.label,
                            overflow: TextOverflow.ellipsis,
                          ),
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
  }
}

class _SettingsTabButton extends StatelessWidget {
  final _SettingsTabData tab;
  final bool selected;
  final VoidCallback onTap;

  const _SettingsTabButton({
    required this.tab,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final primary = Theme.of(context).colorScheme.primary;

    final foreground = selected ? primary : colors.textSecondary;

    return Semantics(
      button: true,
      selected: selected,
      child: Material(
        color: selected ? colors.selected : Colors.transparent,
        borderRadius: AppRadius.medium,
        child: InkWell(
          onTap: onTap,
          borderRadius: AppRadius.medium,
          child: ConstrainedBox(
            constraints: const BoxConstraints(
              minHeight: AppSpacing.minTouchTarget,
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(tab.icon, size: 16, color: foreground),
                  const SizedBox(width: AppSpacing.sm),
                  Text(
                    tab.label,
                    style: context.appText.labelMedium?.copyWith(
                      color: foreground,
                      fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _SettingsTabData {
  final _SettingsSection section;
  final IconData icon;
  final String label;

  const _SettingsTabData({
    required this.section,
    required this.icon,
    required this.label,
  });
}

class _SecurityOverview extends StatelessWidget {
  const _SecurityOverview();

  @override
  Widget build(BuildContext context) {
    final access = context.watch<PermissionCubit>().state;
    final verified = access.snapshot != null;
    return ListView(
      shrinkWrap: true,
      primary: false,
      physics: const NeverScrollableScrollPhysics(),
      padding: const EdgeInsets.symmetric(vertical: 8),
      children: [
        Card(
          child: ListTile(
            leading: Icon(
              verified ? Icons.verified_user_outlined : Icons.security_outlined,
            ),
            title: const Text('Workspace access'),
            subtitle: Text(
              verified
                  ? '${access.snapshot!.roles.length} roles · ${access.snapshot!.permissions.length} permissions. The server checks each protected action.'
                  : 'Access could not be verified.',
            ),
          ),
        ),
        if (access.allows('Audit.Read'))
          Card(
            child: ListTile(
              leading: const Icon(Icons.history_rounded),
              title: const Text('Audit logs'),
              subtitle: const Text(
                'Inspect authorized workspace operations and changes.',
              ),
              trailing: const WebIcon(Icons.chevron_right_rounded),
              onTap: () {
                if (context.read<PermissionCubit>().state.allows(
                  'Audit.Read',
                )) {
                  context.push(AppRoutes.audit);
                }
              },
            ),
          ),
        Card(
          child: ListTile(
            leading: const Icon(Icons.lock_reset),
            title: const Text('Recover password'),
            subtitle: const Text('Use the existing email verification flow.'),
            onTap: () => context.push(AppRoutes.forgotPassword),
          ),
        ),
        Card(
          child: ListTile(
            leading: const Icon(Icons.logout),
            title: const Text('Log out'),
            onTap: () => confirmAccountLogout(context),
          ),
        ),
        const Card(
          child: ListTile(
            leading: Icon(Icons.info_outline_rounded),
            title: Text('Account security'),
            subtitle: Text(
              'Password recovery verifies your email. Active session management is not available here.',
            ),
          ),
        ),
      ],
    );
  }
}
