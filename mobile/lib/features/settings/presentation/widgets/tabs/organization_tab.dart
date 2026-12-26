import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:syntrace/core/permissions/permission_cubit.dart';
import 'package:syntrace/core/models/user_model.dart';
import 'package:syntrace/core/services/current_user_service.dart';
import 'package:syntrace/shared/widgets/design_system/design_system.dart';

class OrganizationTab extends StatelessWidget {
  const OrganizationTab({super.key, this.embedded = false});
  final bool embedded;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<UserModel?>(
      valueListenable: CurrentUserService.instance.userNotifier,
      builder: (context, user, _) {
        if (user == null) {
          return const Center(
            child: Text('Workspace information unavailable.'),
          );
        }

        return SingleChildScrollView(
          primary: embedded ? false : null,
          physics: embedded ? const NeverScrollableScrollPhysics() : null,
          padding: const EdgeInsets.all(6),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const AppSectionHeader(
                title: 'Organization',
                subtitle: 'Your connected engineering workspace.',
              ),
              const SizedBox(height: 20),
              _OrganizationCard(user: user),
            ],
          ),
        );
      },
    );
  }
}

class _OrganizationCard extends StatelessWidget {
  final UserModel user;

  const _OrganizationCard({required this.user});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    final companyName = user.companyName?.trim() ?? '';

    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  color: scheme.primary.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Icon(
                  Icons.business_outlined,
                  size: 22,
                  color: scheme.primary,
                ),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('YOUR WORKSPACE', style: theme.textTheme.labelSmall),
                    const SizedBox(height: 6),
                    Text(
                      companyName.isNotEmpty
                          ? companyName
                          : 'Organization name not provided',
                      style: theme.textTheme.titleLarge,
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 20),
          const Divider(),
          const SizedBox(height: 12),
          _DetailRow(label: 'Signed in as', value: user.name),
          const SizedBox(height: 14),
          _DetailRow(label: 'Email', value: user.email),
          const SizedBox(height: 14),
          _DetailRow(
            label: 'Workspace role',
            value: context.watch<PermissionCubit>().state.isCompanyManager
                ? 'Organization Manager'
                : (context
                          .watch<PermissionCubit>()
                          .state
                          .snapshot
                          ?.roles
                          .map((r) => r.name)
                          .join(', ') ??
                      'Unverified'),
          ),
        ],
      ),
    );
  }
}

class _DetailRow extends StatelessWidget {
  final String label;
  final String value;

  const _DetailRow({required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Text(
            label,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ),
        const SizedBox(width: 16),
        Expanded(
          flex: 2,
          child: Text(
            value.isEmpty ? 'Unavailable' : value,
            textAlign: TextAlign.end,
            style: theme.textTheme.bodyMedium,
          ),
        ),
      ],
    );
  }
}
