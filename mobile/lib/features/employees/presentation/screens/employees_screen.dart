import 'package:flutter/material.dart';
import 'package:syntrace/shared/widgets/layouts/compact_refresh_list.dart';
import 'package:syntrace/core/permissions/permission_runtime.dart';
import 'package:syntrace/core/permissions/permission_detail_boundary.dart';
import '../../data/models/employee_update_request.dart';
import '../widgets/employee_edit_dialog.dart';
import 'package:go_router/go_router.dart';
import 'package:syntrace/core/router/routes.dart';
import 'package:syntrace/core/cache/cache_scope.dart';
import 'package:syntrace/core/cache/cache_session_guard.dart';
import 'package:syntrace/features/role/data/roles_repository.dart';
import '../../data/employees_repository.dart';
import '../widgets/employee_roles_dialog.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import 'package:syntrace/core/models/user_model.dart';
import 'package:syntrace/core/services/current_user_service.dart';
import 'package:syntrace/features/employees/data/models/employee_model.dart';
import 'package:syntrace/features/employees/presentation/cubit/employees_cubit.dart';
import 'package:syntrace/features/employees/presentation/cubit/employees_state.dart';
import 'package:syntrace/features/employees/presentation/screens/add_employee_screen.dart';
import 'package:syntrace/shared/widgets/design_system/design_system.dart';

class AllEmployeesScreen extends StatefulWidget {
  const AllEmployeesScreen({super.key});

  @override
  State<AllEmployeesScreen> createState() => _AllEmployeesScreenState();
}

class _AllEmployeesScreenState extends State<AllEmployeesScreen> {
  final _searchController = TextEditingController();

  String _query = '';

  @override
  void initState() {
    super.initState();

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;

      final cubit = context.read<EmployeesCubit>();

      if (cubit.state is EmployeesInitial) {
        cubit.loadEmployees();
      }
    });
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _openAddMember() async {
    final cubit = context.read<EmployeesCubit>();

    final scope = CacheScope.fromCurrentUser();
    if (scope == null ||
        !cubit.canCreate ||
        cubit.isBusy ||
        cubit.state is! EmployeesLoaded ||
        (cubit.state as EmployeesLoaded).isFromCache) {
      return;
    }
    final guard = CacheSessionGuard.capture(scope);

    final created = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) =>
            BlocProvider.value(value: cubit, child: const AddEmployeeScreen()),
      ),
    );

    if (!mounted || !guard.isValid) return;

    if (created == true) {
      _showMessage('Member created successfully.');
    }
  }

  void _showMessage(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(content: Text(message), behavior: SnackBarBehavior.floating),
      );
  }

  Future<void> _changeRole(EmployeeModel employee) async {
    final cubit = context.read<EmployeesCubit>();
    final scope = CacheScope.fromCurrentUser();
    if (scope == null || !cubit.canAssign || cubit.isBusy) return;
    final guard = CacheSessionGuard.capture(scope);
    if (employee.id.isEmpty ||
        employee.id == scope.userId ||
        cubit.state is! EmployeesLoaded ||
        (cubit.state as EmployeesLoaded).isFromCache) {
      return;
    }
    final repository = EmployeesRepository();
    final success = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => EmployeeRolesDialog(
        memberName: employee.fullName,
        isAuthorized: () => guard.isValid && cubit.canAssign,
        loadAssigned: () => repository.getAssignedRoles(employee.id),
        loadAvailable: () async {
          guard.ensureValid();
          final result = await RolesRepository().getAllRoles();
          guard.ensureValid();
          if (!result.success || result.data == null) {
            throw StateError(result.message);
          }
          return {for (final role in result.data!) role.id: role.name};
        },
        save: (snapshot, ids) => repository.replaceAssignedRoles(snapshot, ids),
      ),
    );
    if (!mounted || !guard.isValid || !cubit.canAssign) return;
    await cubit.refresh();
    if (!mounted || !guard.isValid) return;
    if (success == true) _showMessage('Member roles updated.');
  }

  Future<void> _editMember(EmployeeModel employee) async {
    final cubit = context.read<EmployeesCubit>();
    final scope = CacheScope.fromCurrentUser();
    final access = PermissionRuntime.instance.cubit.state;
    if (scope == null ||
        scope.userId == employee.id ||
        !cubit.canUpdate ||
        cubit.isBusy ||
        !access.allows('Employees.Update')) {
      return;
    }
    final guard = CacheSessionGuard.capture(scope);
    final request = await showDialog<EmployeeUpdateRequest>(
      context: context,
      builder: (_) => PermissionDetailBoundary(
        access: access,
        child: EmployeeEditDialog(employee: employee),
      ),
    );
    if (!mounted || request == null || !guard.isValid || !cubit.canUpdate) {
      return;
    }
    final success = await cubit.updateEmployee(request);
    if (!mounted || !guard.isValid) return;
    _showMessage(
      success
          ? 'Member updated.'
          : 'Update not confirmed. Refresh before retrying.',
    );
  }

  Future<void> _deleteMember(EmployeeModel employee) async {
    final cubit = context.read<EmployeesCubit>();

    final scope = CacheScope.fromCurrentUser();
    if (scope == null ||
        !cubit.canDelete ||
        cubit.isBusy ||
        employee.id.isEmpty ||
        scope.userId == employee.id ||
        cubit.state is! EmployeesLoaded ||
        (cubit.state as EmployeesLoaded).isFromCache) {
      return;
    }
    final guard = CacheSessionGuard.capture(scope);

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          title: const Text('Remove member?'),
          content: Text(
            'Remove ${employee.fullName} from '
            'your workspace? This action cannot be undone.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('Cancel'),
            ),
            TextButton(
              style: TextButton.styleFrom(
                foregroundColor: Theme.of(dialogContext).colorScheme.error,
              ),
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('Remove'),
            ),
          ],
        );
      },
    );

    if (!mounted || !guard.isValid || confirmed != true || !cubit.canDelete) {
      return;
    }

    final success = await cubit.deleteEmployee(employee.id);

    if (!mounted || !guard.isValid) return;

    if (success) {
      _showMessage('Member removed successfully.');
    }
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<UserModel?>(
      valueListenable: CurrentUserService.instance.userNotifier,
      builder: (context, user, _) {
        if (user == null) {
          return const Scaffold(
            body: Center(child: Text('Session unavailable.')),
          );
        }

        final canCreate = context.read<EmployeesCubit>().canCreate;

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
            title: const Text('Team members'),
          ),
          body: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1100),
              child: SafeArea(
                child: BlocBuilder<EmployeesCubit, EmployeesState>(
                  builder: (context, state) {
                    return Column(
                      children: [
                        Padding(
                          padding: const EdgeInsets.fromLTRB(11, 8, 11, 10),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              AppSectionHeader(
                                title: 'Your team',
                                subtitle: state is EmployeesLoaded
                                    ? '${state.employees.length} workspace members'
                                    : 'Manage workspace access',
                                action: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    IconButton(
                                      tooltip: 'Refresh members',
                                      onPressed:
                                          context.read<EmployeesCubit>().isBusy
                                          ? null
                                          : context
                                                .read<EmployeesCubit>()
                                                .refresh,
                                      icon: const Icon(Icons.refresh),
                                    ),
                                    if (canCreate &&
                                        MediaQuery.sizeOf(context).width > 760)
                                      AppButton(
                                        fullWidth: false,
                                        label: 'Add member',
                                        icon: Icons.person_add_outlined,
                                        onPressed:
                                            state is EmployeesLoaded &&
                                                !state.isFromCache
                                            ? _openAddMember
                                            : null,
                                      ),
                                    if (canCreate &&
                                        MediaQuery.sizeOf(context).width <= 760)
                                      IconButton.filled(
                                        tooltip: 'Add member',
                                        icon: const Icon(
                                          Icons.person_add_outlined,
                                        ),
                                        onPressed:
                                            state is EmployeesLoaded &&
                                                !state.isFromCache
                                            ? _openAddMember
                                            : null,
                                      ),
                                  ],
                                ),
                              ),
                              const SizedBox(height: 9),
                              TextField(
                                controller: _searchController,
                                onChanged: (value) {
                                  setState(() {
                                    _query = value.trim().toLowerCase();
                                  });
                                },
                                decoration: InputDecoration(
                                  hintText: 'Search members...',
                                  prefixIcon: const Icon(Icons.search),
                                  suffixIcon: _query.isEmpty
                                      ? null
                                      : IconButton(
                                          tooltip: 'Clear search',
                                          icon: const Icon(Icons.close),
                                          onPressed: () {
                                            _searchController.clear();

                                            setState(() {
                                              _query = '';
                                            });
                                          },
                                        ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        Expanded(child: _buildContent(state, user)),
                      ],
                    );
                  },
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildContent(EmployeesState state, UserModel user) {
    if (state is EmployeesLoading || state is EmployeesInitial) {
      return const Center(child: CircularProgressIndicator());
    }

    if (state is EmployeesError) {
      return _EmployeesFeedback(
        icon: Icons.cloud_off_outlined,
        title: 'Unable to load members',
        message: state.message,
        actionLabel: 'Try again',
        onAction: context.read<EmployeesCubit>().loadEmployees,
      );
    }

    if (state is! EmployeesLoaded) {
      return const SizedBox.shrink();
    }

    final employees = state.employees.where((employee) {
      return _query.isEmpty ||
          employee.fullName.toLowerCase().contains(_query) ||
          employee.email.toLowerCase().contains(_query) ||
          employee.roleNames.any(
            (role) => workspaceRoleLabel(role).toLowerCase().contains(_query),
          );
    }).toList();

    if (employees.isEmpty) {
      if (_query.isEmpty && MediaQuery.sizeOf(context).width <= 760) {
        return CompactRefreshList(
          onRefresh: context.read<EmployeesCubit>().refresh,
          itemCount: 0,
          itemBuilder: (context, index) => const SizedBox.shrink(),
          empty: const Text('No members yet. Pull down to refresh.'),
        );
      }
      return _EmployeesFeedback(
        icon: _query.isEmpty ? Icons.people_outline : Icons.search_off,
        title: _query.isEmpty ? 'No members yet' : 'No matching members',
        message: _query.isEmpty
            ? 'No team members were returned.'
            : 'Try a different name, email or role.',
        actionLabel: _query.isEmpty ? 'Refresh' : 'Clear search',
        onAction: _query.isEmpty
            ? context.read<EmployeesCubit>().refresh
            : () {
                _searchController.clear();

                setState(() => _query = '');
              },
      );
    }

    return Column(
      children: [
        if (state.isFromCache)
          const Padding(
            padding: EdgeInsets.all(8),
            child: Text('Saved data — read only'),
          ),
        Expanded(
          child: RefreshIndicator(
            onRefresh: context.read<EmployeesCubit>().refresh,
            child: ListView.separated(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: EdgeInsets.fromLTRB(
                MediaQuery.sizeOf(context).width <= 760 ? 10 : 20,
                0,
                MediaQuery.sizeOf(context).width <= 760 ? 10 : 20,
                16,
              ),
              itemCount: employees.length,
              separatorBuilder: (_, _) => const SizedBox(height: 8),
              itemBuilder: (context, index) {
                final employee = employees[index];

                final isCurrentUser = employee.id == user.id;

                return _EmployeeCard(
                  employee: employee,
                  isCurrentUser: isCurrentUser,
                  canUpdate:
                      !state.isFromCache &&
                      !isCurrentUser &&
                      employee.id.isNotEmpty &&
                      context.read<EmployeesCubit>().canUpdate,
                  onEdit: () => _editMember(employee),
                  canAssign:
                      !state.isFromCache &&
                      !isCurrentUser &&
                      employee.id.isNotEmpty &&
                      context.read<EmployeesCubit>().canAssign,
                  canDelete:
                      !state.isFromCache &&
                      !isCurrentUser &&
                      employee.id.isNotEmpty &&
                      context.read<EmployeesCubit>().canDelete,
                  onChangeRole: () => _changeRole(employee),
                  onDelete: () => _deleteMember(employee),
                );
              },
            ),
          ),
        ),
      ],
    );
  }
}

class _EmployeeCard extends StatelessWidget {
  final EmployeeModel employee;
  final bool isCurrentUser;
  final bool canAssign;
  final bool canDelete;
  final bool canUpdate;
  final VoidCallback onEdit;
  final VoidCallback onChangeRole;
  final VoidCallback onDelete;

  const _EmployeeCard({
    required this.employee,
    required this.isCurrentUser,
    required this.canAssign,
    required this.canDelete,
    required this.canUpdate,
    required this.onEdit,
    required this.onChangeRole,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return AppCard(
      padding: const EdgeInsets.all(10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          CircleAvatar(
            radius: 17,
            backgroundColor: scheme.primary.withValues(alpha: 0.12),
            child: Text(
              employee.initials.isEmpty ? '?' : employee.initials,
              style: TextStyle(
                color: scheme.primary,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          const SizedBox(width: 9),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  employee.fullName.isEmpty
                      ? employee.email
                      : employee.fullName,
                  style: theme.textTheme.titleSmall,
                ),
                const SizedBox(height: 4),
                Text(
                  employee.email,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 5,
                  runSpacing: 4,
                  children: [
                    if (employee.roleNames.isEmpty)
                      const AppStatusBadge(
                        label: 'No roles',
                        tone: AppStatusTone.neutral,
                        showDot: false,
                      ),
                    for (final role in employee.roleNames)
                      AppStatusBadge(
                        label: workspaceRoleLabel(role),
                        tone: role.trim().toLowerCase() == 'admin'
                            ? AppStatusTone.info
                            : AppStatusTone.neutral,
                        showDot: false,
                      ),
                    if (isCurrentUser)
                      const AppStatusBadge(
                        label: 'You',
                        tone: AppStatusTone.neutral,
                        showDot: false,
                      ),
                  ],
                ),
              ],
            ),
          ),
          if (canAssign || canDelete || canUpdate)
            PopupMenuButton<String>(
              tooltip: 'Manage member',
              icon: const Icon(Icons.more_vert),
              onSelected: (value) {
                if (value == 'edit') onEdit();
                if (value == 'role') onChangeRole();
                if (value == 'delete') onDelete();
              },
              itemBuilder: (_) => [
                if (canUpdate)
                  const PopupMenuItem(
                    value: 'edit',
                    child: Text('Edit member'),
                  ),
                if (canAssign)
                  const PopupMenuItem(
                    value: 'role',
                    child: Text('Manage roles'),
                  ),
                if (canDelete)
                  PopupMenuItem(
                    value: 'delete',
                    child: Text(
                      'Remove member',
                      style: TextStyle(color: scheme.error),
                    ),
                  ),
              ],
            ),
        ],
      ),
    );
  }
}

class _EmployeesFeedback extends StatelessWidget {
  final IconData icon;
  final String title;
  final String message;
  final String actionLabel;
  final VoidCallback onAction;

  const _EmployeesFeedback({
    required this.icon,
    required this.title,
    required this.message,
    required this.actionLabel,
    required this.onAction,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 48, color: theme.colorScheme.onSurfaceVariant),
            const SizedBox(height: 16),
            Text(
              title,
              style: theme.textTheme.titleLarge,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 8),
            Text(
              message,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium,
            ),
            const SizedBox(height: 20),
            AppButton(
              label: actionLabel,
              fullWidth: false,
              onPressed: onAction,
            ),
          ],
        ),
      ),
    );
  }
}
