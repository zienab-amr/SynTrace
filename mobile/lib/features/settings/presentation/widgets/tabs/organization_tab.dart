import 'package:syntrace/shared/widgets/layouts/app_page_scaffold.dart';
import 'package:material_ui/material_ui.dart';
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
    final companyName = user.companyName?.trim() ?? '';
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          WorkspaceBanner(
            mark: const Icon(Icons.business_outlined),
            title: companyName.isNotEmpty
                ? companyName : 'Organization name not provided',
            description: 'YOUR WORKSPACE',
          ),
          const SizedBox(height: 18),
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

    if (MediaQuery.sizeOf(context).width < 600 ||
        MediaQuery.textScalerOf(context).scale(14) > 18) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: theme.textTheme.labelSmall),
          const SizedBox(height: 4),
          SelectableText(value, style: theme.textTheme.bodyMedium),
        ],
      );
    }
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
