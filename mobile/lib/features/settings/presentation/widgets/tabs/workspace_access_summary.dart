import 'package:syntrace/shared/widgets/design_system/app_expansion_tile.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:syntrace/core/models/user_model.dart';
import 'package:syntrace/core/permissions/permission_cubit.dart';
import 'package:syntrace/core/permissions/permission_runtime.dart';
import 'package:syntrace/core/permissions/permission_state.dart';

String workspaceRoleLabel(String role) =>
    role.trim().toLowerCase() == 'admin' ? 'Organization Manager' : role;

class WorkspaceAccessSummary extends StatelessWidget {
  const WorkspaceAccessSummary({super.key, required this.user});
  final UserModel user;

  String _label(String key) {
    final action = key.split('.').last;
    return action.replaceAllMapped(
      RegExp(r'([a-z0-9])([A-Z])'),
      (m) => '${m[1]} ${m[2]}',
    );
  }

  @override
  Widget build(BuildContext context) {
    final access = context.watch<PermissionCubit>().state;
    final candidate = access.snapshot;
    final snapshot =
        candidate != null &&
            candidate.employeeId == user.id &&
            candidate.companyId == user.tenantId
        ? candidate
        : null;
    final modules = <String, List<String>>{};
    if (snapshot != null) {
      for (final key in snapshot.permissions.toList()..sort()) {
        final module = key.split('.').first;
        (modules[module] ??= []).add(key);
      }
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                'Workspace access',
                style: Theme.of(context).textTheme.titleSmall,
              ),
            ),
            IconButton(
              tooltip: 'Refresh access',
              onPressed: access.status == PermissionStatus.loading
                  ? null
                  : () => PermissionRuntime.instance.refresh(),
              icon: const Icon(Icons.refresh_rounded),
            ),
          ],
        ),
        if (snapshot == null)
          if (access.status == PermissionStatus.loading)
            const LinearProgressIndicator()
          else
            const Text('Access could not be verified. Refresh to retry.')
        else if (modules.isEmpty)
          const Text('No feature permissions granted.')
        else ...[
          Text(
            '${snapshot.roles.length} assigned roles · ${snapshot.permissions.length} effective permissions',
          ),
          const SizedBox(height: 8),
          const Text(
            'Project and provider access are independently checked by the server.',
          ),
          AppExpansionTile(
            tilePadding: EdgeInsets.zero,
            title: const Text('View effective permissions'),
            subtitle: Text('${modules.length} modules'),
            children: [
          for (final module in modules.entries)
            AppExpansionTile(
              tilePadding: EdgeInsets.zero,
              title: Text(module.key),
              subtitle: Text('${module.value.length} granted'),
              children: [
                for (final key in module.value) _AccessRow(_label(key)),
              ],
            ),
            ],
          ),
        ],
      ],
    );
  }
}

class _AccessRow extends StatelessWidget {
  const _AccessRow(this.label);

  final String label;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 5),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(
          Icons.check_circle_outline,
          size: 18,
          color: Theme.of(context).colorScheme.primary,
        ),
        const SizedBox(width: 10),
        Expanded(child: Text(label)),
      ],
    ),
  );
}
