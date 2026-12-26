import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:syntrace/core/permissions/permission_cubit.dart';
import 'package:syntrace/core/cache/cache_scope.dart';
import 'package:syntrace/core/services/self_profile_session_guard.dart';
import 'package:syntrace/core/services/current_user_service.dart';
import 'package:syntrace/core/services/self_profile_service.dart';
import 'package:syntrace/core/theme/app_theme_extension.dart';
import 'package:syntrace/features/settings/presentation/cubit/settings_cubit.dart';

import 'profile_edit_dialog.dart';
import 'workspace_access_summary.dart';

class ProfileTab extends StatefulWidget {
  const ProfileTab({super.key, this.embedded = false});
  final bool embedded;

  @override
  State<ProfileTab> createState() => _ProfileTabState();
}

class _ProfileTabState extends State<ProfileTab> {
  final _profileService = SelfProfileService();
  bool _openingEditor = false;

  Future<void> _editProfile() async {
    if (_openingEditor) return;
    final scope = CacheScope.fromCurrentUser();
    if (scope == null) return;

    final guard = SelfProfileSessionGuard.capture(scope);
    setState(() => _openingEditor = true);

    try {
      final details = await _profileService.refresh();
      if (!mounted || !guard.isValid) return;

      final updated = await showDialog<SelfProfileDetails>(
        context: context,
        barrierDismissible: false,
        builder: (_) => ProfileEditDialog(
          details: details,
          guard: guard,
          service: _profileService,
        ),
      );

      if (!mounted || !guard.isValid || updated == null) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Profile updated successfully.')),
      );
    } catch (_) {
      if (!mounted || !guard.isValid) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Unable to load your profile. Please try again.'),
        ),
      );
    } finally {
      if (mounted) setState(() => _openingEditor = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final session = CurrentUserService.instance;
    final colors = context.appColors;

    return ValueListenableBuilder(
      valueListenable: session.userNotifier,
      builder: (context, user, _) {
        if (user == null) {
          return const Center(child: Text('Profile unavailable'));
        }

        final snapshot = context.watch<PermissionCubit>().state.snapshot;
        final roles =
            snapshot != null &&
                snapshot.employeeId == user.id &&
                snapshot.companyId == user.tenantId
            ? snapshot.roles.map((role) => role.name).toList()
            : const <String>[];
        final name = user.name.trim();
        final parts = name.split(RegExp(r'\s+'));

        final initials = name.isEmpty
            ? '?'
            : parts.length == 1
            ? parts.first[0].toUpperCase()
            : '${parts.first[0]}${parts.last[0]}'.toUpperCase();

        return ListView(
          shrinkWrap: widget.embedded,
          primary: widget.embedded ? false : null,
          physics: widget.embedded
              ? const NeverScrollableScrollPhysics()
              : null,
          padding: const EdgeInsets.fromLTRB(0, 6, 0, 16),
          children: [
            _ProfileCard(
              children: [
                Row(
                  children: [
                    CircleAvatar(
                      radius: 28,
                      backgroundColor: colors.selected,
                      child: Text(
                        initials,
                        style: TextStyle(
                          color: colors.textPrimary,
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            name.isEmpty ? 'Name unavailable' : name,
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                          const SizedBox(height: 6),
                          Text(
                            user.companyName?.isNotEmpty == true
                                ? user.companyName!
                                : 'Workspace member',
                            style: TextStyle(color: colors.textSecondary),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Align(
                  alignment: Alignment.centerLeft,
                  child: FilledButton(
                    onPressed: _openingEditor ? null : _editProfile,
                    style: FilledButton.styleFrom(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 18,
                        vertical: 10,
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                    child: _openingEditor
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Text('Edit Profile'),
                  ),
                ),
                LayoutBuilder(
                  builder: (context, bounds) {
                    final width = bounds.maxWidth >= 620
                        ? (bounds.maxWidth - 16) / 2
                        : bounds.maxWidth;
                    return Wrap(
                      spacing: 16,
                      runSpacing: 12,
                      children: [
                        for (final field in [
                          _ProfileField(label: 'Full name', value: user.name),
                          _ProfileField(
                            label: 'Email address',
                            value: user.email,
                          ),
                          _ProfileField(
                            label: 'Phone number',
                            value: user.phoneNumber ?? '',
                          ),
                          _ProfileField(
                            label: 'Organization',
                            value: user.companyName ?? '',
                          ),
                        ])
                          SizedBox(width: width, child: field),
                      ],
                    );
                  },
                ),
              ],
            ),
            const SizedBox(height: 16),
            _ProfileCard(
              children: [
                Text(
                  'Workspace roles',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 14),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final role in roles)
                      Chip(label: Text(workspaceRoleLabel(role))),
                  ],
                ),
                if (roles.isEmpty) const Text('No verified roles available.'),
                const SizedBox(height: 20),
                WorkspaceAccessSummary(
                  key: ValueKey((user.tenantId, user.id, roles.join('|'))),
                  user: user,
                ),
              ],
            ),
            const SizedBox(height: 12),
            Align(
              alignment: Alignment.centerLeft,
              child: OutlinedButton.icon(
                onPressed: () => confirmAccountLogout(context),
                icon: Icon(Icons.logout_rounded, color: colors.error, size: 18),
                label: Text('Log out', style: TextStyle(color: colors.error)),
              ),
            ),
          ],
        );
      },
    );
  }
}

Future<void> confirmAccountLogout(BuildContext context) async {
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: const Text('Log out?'),
      content: const Text(
        'You will need to sign in again to access your workspace.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialogContext, false),
          child: const Text('Cancel'),
        ),
        TextButton(
          onPressed: () => Navigator.pop(dialogContext, true),
          child: const Text('Log out'),
        ),
      ],
    ),
  );

  if (confirmed == true && context.mounted) {
    await context.read<SettingsCubit>().logout();
  }
}

class _ProfileCard extends StatelessWidget {
  final List<Widget> children;

  const _ProfileCard({required this.children});

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: colors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: children,
      ),
    );
  }
}

class _ProfileField extends StatelessWidget {
  final String label;
  final String value;

  const _ProfileField({required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: TextStyle(color: colors.textSecondary, fontSize: 12),
        ),
        const SizedBox(height: 8),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
          decoration: BoxDecoration(
            color: colors.surfaceMuted,
            borderRadius: BorderRadius.circular(10),
          ),
          child: SelectableText(
            value.trim().isEmpty ? 'Not available' : value,
            style: TextStyle(color: colors.textPrimary, fontSize: 14),
          ),
        ),
      ],
    );
  }
}
