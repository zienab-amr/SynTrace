import 'package:flutter/material.dart';
import 'package:syntrace/shared/widgets/layouts/compact_refresh_list.dart';
import 'package:go_router/go_router.dart';
import 'package:syntrace/core/router/routes.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../data/models/role_model.dart';
import '../../data/role_permissions_repository.dart';

import 'package:syntrace/core/permissions/permission_runtime.dart';

import 'role_permissions_dialog.dart';
import '../cubit/roles_cubit.dart';
import '../cubit/roles_state.dart';

class RolesScreen extends StatefulWidget {
  const RolesScreen({super.key});

  @override
  State<RolesScreen> createState() => _RolesScreenState();
}

class _RolesScreenState extends State<RolesScreen> {
  @override
  void initState() {
    super.initState();
    context.read<RolesCubit>().fetchRoles();
  }

  bool _reserved(RoleModel role) => role.name.trim().toLowerCase() == 'admin';

  Future<void> _edit([RoleModel? role]) async {
    final cubit = context.read<RolesCubit>();
    if (!(role == null ? cubit.canCreate : cubit.canUpdate) ||
        cubit.state is! RolesLoaded ||
        (role != null && _reserved(role))) {
      return;
    }
    final name = await showDialog<String>(
      context: context,
      builder: (_) => _RoleNameDialog(initialName: role?.name),
    );
    if (!mounted ||
        name == null ||
        !(role == null ? cubit.canCreate : cubit.canUpdate) ||
        cubit.state is! RolesLoaded) {
      return;
    }
    if (role == null) {
      final previous = (cubit.state as RolesLoaded).roles
          .map((r) => r.id)
          .toSet();
      await cubit.createRole(name, '');
      if (!mounted || !cubit.canManage) return;
      final loaded = cubit.state;
      if (loaded is RolesLoaded) {
        final matches = loaded.roles
            .where(
              (r) =>
                  !previous.contains(r.id) &&
                  r.name.trim().toLowerCase() == name.trim().toLowerCase(),
            )
            .toList();
        if (matches.length == 1 && cubit.canEditPermissions) {
          await _openRolePermissions(matches.single);
        } else {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text(
                'Refresh roles and configure access for the new role.',
              ),
            ),
          );
        }
      }
    } else if (name != role.name) {
      await cubit.updateRole(role.id, name);
    }
  }

  Future<void> _openRolePermissions(RoleModel role) async {
    final cubit = context.read<RolesCubit>();
    if (!cubit.canEditPermissions || cubit.state is! RolesLoaded) return;
    final runtime = PermissionRuntime.instance;
    if (!runtime.cubit.allows('Roles.ManagePermissions')) {
      await runtime.refresh();
      if (!mounted || !cubit.canManage) return;
    }
    if (!runtime.cubit.allows('Roles.ManagePermissions')) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Permission management access is unavailable.'),
        ),
      );
      return;
    }
    final RolePermissionsRepository repository;
    try {
      repository = RolePermissionsRepository.forCurrentSession();
    } catch (_) {
      return;
    }
    final changed = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => RolePermissionsDialog(
        roleId: role.id,
        roleName: _reserved(role) ? 'Organization Manager' : role.name,
        repository: repository,
      ),
    );
    if (changed == true) {
      await runtime.refresh();
      if (!mounted || !cubit.canManage) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Role permissions saved.')));
    }
  }

  Future<void> _delete(RoleModel role) async {
    final cubit = context.read<RolesCubit>();
    if (!cubit.canDelete || cubit.state is! RolesLoaded || _reserved(role)) {
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Delete role?'),
        content: Text(
          'Delete ${role.name}? Employees must be reassigned before a role in use can be deleted.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (!mounted ||
        confirmed != true ||
        !cubit.canDelete ||
        cubit.state is! RolesLoaded) {
      return;
    }
    await cubit.deleteRole(role.id);
  }

  @override
  Widget build(BuildContext context) {
    return BlocConsumer<RolesCubit, RolesState>(
      listener: (context, state) {
        if (state is RolesError || state is RolesActionSuccess) {
          final message = state is RolesError
              ? state.message
              : (state as RolesActionSuccess).message;
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(SnackBar(content: Text(message)));
        }
      },
      builder: (context, state) {
        final cubit = context.read<RolesCubit>();
        final ready = cubit.canCreate && state is RolesLoaded;
        return Scaffold(
          appBar: AppBar(
            leading: IconButton(
              tooltip: 'Back',
              icon: const Icon(Icons.arrow_back_rounded),
              onPressed: () {
                if (context.canPop()) {
                  context.pop();
                } else {
                  context.go(AppRoutes.workspace);
                }
              },
            ),
            title: const Text(
              'Roles & permissions',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            actions: [
              if (ready)
                TextButton.icon(
                  onPressed: () => _edit(),
                  icon: const Icon(Icons.add, size: 18),
                  label: const Text('New role'),
                ),
              if (MediaQuery.sizeOf(context).width > 760)
                IconButton(
                  tooltip: 'Refresh roles',
                  onPressed: cubit.canManage && state is! RolesLoading
                      ? cubit.fetchRoles
                      : null,
                  icon: const Icon(Icons.refresh),
                ),
            ],
          ),
          body: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1080),
              child: _body(state, cubit),
            ),
          ),
        );
      },
    );
  }

  Widget _body(RolesState state, RolesCubit cubit) {
    if (!cubit.canManage) {
      return const Center(
        child: Text('Role read access required. Reopen this page.'),
      );
    }
    if (state is RolesLoading ||
        state is RolesInitial ||
        state is RolesActionSuccess) {
      return const Center(child: CircularProgressIndicator());
    }
    if (state is RolesError) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(state.message, textAlign: TextAlign.center),
              const SizedBox(height: 12),
              OutlinedButton(
                onPressed: cubit.fetchRoles,
                child: const Text('Refresh'),
              ),
            ],
          ),
        ),
      );
    }
    if (state is! RolesLoaded) return const SizedBox.shrink();
    if (state.roles.isEmpty) {
      return CompactRefreshList(
        onRefresh: cubit.fetchRoles,
        itemCount: 0,
        itemBuilder: (context, index) => const SizedBox.shrink(),
        empty: const Text('No roles found. Create a role to manage access.'),
      );
    }
    return RefreshIndicator(
      onRefresh: cubit.fetchRoles,
      child: ListView.separated(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 28),
        itemCount: state.roles.length + 1,
        separatorBuilder: (_, index) => const SizedBox(height: 10),
        itemBuilder: (context, index) {
          final theme = Theme.of(context);
          final colors = theme.colorScheme;
          if (index == 0) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'ACCESS CONTROL',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: colors.primary,
                    letterSpacing: .8,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  'Choose what each role can do. Changes apply to every employee holding that role.',
                  style: theme.textTheme.bodySmall,
                ),
                const SizedBox(height: 8),
                Text(
                  '${state.roles.length} ${state.roles.length == 1 ? "role" : "roles"}',
                  style: theme.textTheme.labelMedium,
                ),
              ],
            );
          }
          final role = state.roles[index - 1];
          final reserved = _reserved(role);
          final canEdit = cubit.canEditPermissions;
          final canRename = !reserved && cubit.canUpdate;
          final canDelete = !reserved && cubit.canDelete;
          return ListTile(
            tileColor: colors.surfaceContainerLow,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
              side: BorderSide(color: colors.outlineVariant),
            ),
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 16,
              vertical: 10,
            ),
            leading: CircleAvatar(
              radius: 17,
              backgroundColor: colors.primary.withValues(alpha: .10),
              foregroundColor: colors.primary,
              child: Icon(
                reserved
                    ? Icons.admin_panel_settings_outlined
                    : Icons.shield_outlined,
                size: 19,
              ),
            ),
            title: Text(
              reserved ? 'Organization Manager' : role.name,
              style: theme.textTheme.titleSmall,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            subtitle: Text(
              reserved ? 'Protected system role' : 'Custom workspace role',
              style: theme.textTheme.bodySmall,
            ),
            onTap: canEdit ? () => _openRolePermissions(role) : null,
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (canEdit && MediaQuery.sizeOf(context).width >= 900)
                  TextButton.icon(
                    onPressed: () => _openRolePermissions(role),
                    icon: const Icon(Icons.tune),
                    label: const Text('Manage permissions'),
                  )
                else if (canEdit)
                  IconButton(
                    tooltip: 'Manage permissions',
                    icon: const Icon(Icons.chevron_right),
                    onPressed: () => _openRolePermissions(role),
                  ),
                if (canRename || canDelete)
                  PopupMenuButton<String>(
                    tooltip: 'Role actions',
                    onSelected: (action) {
                      if (action == 'rename') {
                        _edit(role);
                      } else if (action == 'delete') {
                        _delete(role);
                      }
                    },
                    itemBuilder: (_) => [
                      if (canRename)
                        const PopupMenuItem(
                          value: 'rename',
                          child: Text('Rename'),
                        ),
                      if (canDelete)
                        const PopupMenuItem(
                          value: 'delete',
                          child: Text('Delete role'),
                        ),
                    ],
                  ),
                if (reserved && !canEdit)
                  const Icon(Icons.lock_outline, size: 18),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _RoleNameDialog extends StatefulWidget {
  final String? initialName;
  const _RoleNameDialog({this.initialName});

  @override
  State<_RoleNameDialog> createState() => _RoleNameDialogState();
}

class _RoleNameDialogState extends State<_RoleNameDialog> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _controller = TextEditingController(
    text: widget.initialName ?? '',
  );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    if (_formKey.currentState?.validate() == true) {
      Navigator.pop(context, _controller.text.trim());
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.initialName == null ? 'Create role' : 'Edit role'),
      content: Form(
        key: _formKey,
        child: TextFormField(
          controller: _controller,
          autofocus: true,
          maxLength: 256,
          textInputAction: TextInputAction.done,
          onFieldSubmitted: (_) => _submit(),
          decoration: const InputDecoration(labelText: 'Role name'),
          validator: (value) {
            final name = value?.trim() ?? '';
            if (name.isEmpty || name.length > 256) {
              return 'Enter a role name (1–256 characters).';
            }
            return null;
          },
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _submit,
          child: Text(
            widget.initialName == null ? 'Create & set access' : 'Save',
          ),
        ),
      ],
    );
  }
}
