import 'package:flutter/material.dart';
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
  const SettingsScreen({super.key, this.openIntegrations = false});

  final bool openIntegrations;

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
              scrollable: false,
              child: IntegrationsTab(),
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
            scrollable: false,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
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

                Expanded(child: _buildContent(selected)),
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
        return const ProfileTab();

      case _SettingsSection.appearance:
        return const AppearanceTab();

      case _SettingsSection.integrations:
        return const IntegrationsTab();

      case _SettingsSection.notifications:
        return PermissionRouteGate(
          path: AppRoutes.notifications,
          builder: (context) => const NotificationPreferencesView(),
        );

      case _SettingsSection.security:
        return const _SecurityOverview();

      case _SettingsSection.organization:
        return BlocProvider(
          create: (context) => EmployeesCubit()..loadEmployees(),
          child: const OrganizationTab(),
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
        if (constraints.maxWidth >= 680) {
          return Wrap(
            spacing: AppSpacing.xs,
            runSpacing: AppSpacing.xs,
            children: buttons,
          );
        }
        return SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              for (final button in buttons)
                Padding(
                  padding: const EdgeInsets.only(right: AppSpacing.xs),
                  child: button,
                ),
            ],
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
              trailing: const Icon(Icons.chevron_right_rounded),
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
