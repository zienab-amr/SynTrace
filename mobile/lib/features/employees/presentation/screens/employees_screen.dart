import 'package:syntrace/shared/widgets/design_system/directory_panel.dart';
import 'package:syntrace/shared/widgets/design_system/workspace_motion.dart';
import 'package:syntrace/shared/widgets/layouts/directory_search.dart';
import 'package:syntrace/shared/widgets/layouts/app_page_scaffold.dart';
import 'package:syntrace/shared/widgets/web_icon.dart';
import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';
import 'package:syntrace/core/router/routes.dart';
import 'package:syntrace/core/permissions/permission_runtime.dart';
import 'package:syntrace/core/permissions/permission_detail_boundary.dart';
import '../../data/models/employee_update_request.dart';
import '../widgets/employee_edit_dialog.dart';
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

class _AllEmployeesScreenState extends State<AllEmployeesScreen>
    with DirectorySearch<AllEmployeesScreen> {
  @override
  String get searchHint => 'Search team…';

  @override
  void searchDirectory(String value) {
    final query = value.trim().toLowerCase();
    if (mounted && query != _query) setState(() => _query = query);
  }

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

        return BlocBuilder<EmployeesCubit, EmployeesState>(
          builder: (context, state) {
            final cubit = context.read<EmployeesCubit>();
            final filtered = state is EmployeesLoaded
                ? _filter(state.employees) : const <EmployeeModel>[];
            return AppPageScaffold(
              title: 'Team',
              subtitle: 'Company employees and their assigned workspace roles.',
              maxContentWidth: 1100,
              actions: [
                IconButton(
                  tooltip: 'Refresh members',
                  onPressed: cubit.isBusy ? null : cubit.refresh,
                  icon: const WebIcon(Icons.refresh),
                ),
                if (cubit.canCreate)
                  AppButton(
                    label: 'Add member',
                    icon: Icons.person_add_outlined,
                    fullWidth: false,
                    onPressed: state is EmployeesLoaded && !state.isFromCache
                        ? _openAddMember
                        : null,
                  ),
              ],
              searchBar: DirectoryPanel(
                kind: DirectoryKind.team,
                count: state is EmployeesLoaded ? filtered.length : null,
                cached: state is EmployeesLoaded && state.isFromCache,
                search: inlineSearch ? TextField(
                controller: directoryController,
                onChanged: searchDirectory,
                decoration: InputDecoration(
                  hintText: 'Search members...',
                  prefixIcon: const WebIcon(Icons.search),
                  suffixIcon: _query.isEmpty
                      ? null
                      : IconButton(
                          tooltip: 'Clear search',
                          icon: const WebIcon(Icons.close),
                          onPressed: () {
                            directoryController.clear();
                            setState(() => _query = '');
                          },
                        ),
                ),
                ) : null,
              ),
              onRefresh: cubit.refresh,
              bodySlivers: _buildContent(state, user, filtered),
            );
          },
        );
      },
    );
  }

  List<EmployeeModel> _filter(List<EmployeeModel> all) =>
      _query.isEmpty ? all : all.where((employee) {
      return (employee.phoneNumber ?? '').contains(_query) ||
          employee.fullName.toLowerCase().contains(_query) ||
          employee.email.toLowerCase().contains(_query) ||
          employee.roleNames.any(
            (role) => workspaceRoleLabel(role).toLowerCase().contains(_query),
          );
    }).toList();

  List<Widget> _buildContent(EmployeesState state, UserModel user,
      List<EmployeeModel> employees) {
    if (state is EmployeesLoading || state is EmployeesInitial) {
      return [
        const SliverToBoxAdapter(
          child: Center(child: CircularProgressIndicator()),
        ),
      ];
    }
    if (state is EmployeesError) {
      return [
        SliverToBoxAdapter(
          child: _EmployeesFeedback(
            icon: Icons.cloud_off_outlined,
            title: 'Unable to load members',
            message: state.message,
            actionLabel: 'Try again',
            onAction: context.read<EmployeesCubit>().loadEmployees,
          ),
        ),
      ];
    }
    if (state is! EmployeesLoaded) return [];
    if (employees.isEmpty) {
      return [
        SliverToBoxAdapter(
          child: _EmployeesFeedback(
            icon: _query.isEmpty ? Icons.people_outline : Icons.search_off,
            title: _query.isEmpty ? 'No members yet' : 'No matching members',
            message: _query.isEmpty
                ? 'No team members were returned.'
                : 'Try a different name, email or role.',
            actionLabel: _query.isEmpty ? 'Refresh' : 'Clear search',
            onAction: _query.isEmpty
                ? context.read<EmployeesCubit>().refresh
                : () {
                    directoryController.clear();

                    setState(() => _query = '');
                  },
          ),
        ),
      ];
    }
    return [
      if (state.isFromCache)
        const SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.all(8),
            child: Text('Saved data — read only'),
          ),
        ),
      SliverList.builder(
        itemCount: employees.length,
        itemBuilder: (context, index) {
          final employee = employees[index];

          final isCurrentUser = employee.id == user.id;

          return WorkspaceArrival(
            index: index,
            child: WorkspaceHover(child: _EmployeeCard(
              last: index == employees.length - 1,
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
            )),
          );
        },
      ),
    ];
  }
}

class _EmployeeCard extends StatelessWidget {
  final bool last;
  final EmployeeModel employee;
  final bool isCurrentUser;
  final bool canAssign;
  final bool canDelete;
  final bool canUpdate;
  final VoidCallback onEdit;
  final VoidCallback onChangeRole;
  final VoidCallback onDelete;

  const _EmployeeCard({
    required this.last,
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

    void openProfile() {
      if (!PermissionRuntime.instance.cubit.allows('Employees.Read') ||
          employee.id.isEmpty) {
        return;
      }
      context.push(AppRoutes.profileDetailsById(Uri.encodeComponent(employee.id)));
    }

    final menu = PopupMenuButton<String>(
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
            );
    return LayoutBuilder(builder: (context, box) {
      if (useTable(context, box.maxWidth)) {
        return DirectoryLine(kind: DirectoryKind.team, last: last, onTap: openProfile, cells: [
          Row(children: [
            CircleAvatar(radius: 16, backgroundColor: scheme.primary.withValues(alpha: .1),
              child: Text(employee.initials.isEmpty ? '?' : employee.initials,
                style: TextStyle(fontSize: 11, color: scheme.primary, fontWeight: FontWeight.w700))),
            const SizedBox(width: 9),
            Expanded(child: Text(employee.fullName.isEmpty ? employee.email : employee.fullName,
              maxLines: 2, overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700))),
          ]),
          DirectoryText(employee.email),
          DirectoryText(employee.phoneNumber),
          Wrap(runSpacing: 4, spacing: 4, children: [
            if (employee.roleNames.isEmpty) const DirectoryText('No roles'),
            for (final role in employee.roleNames)
              AppStatusBadge(label: workspaceRoleLabel(role), showDot: false),
          ]),
          if (canAssign || canDelete || canUpdate) menu
          else DirectoryText(isCurrentUser ? 'You' : null),
        ]);
      }
      return Padding(
        padding: const EdgeInsets.only(top: 8),
        child: AppCard(
      onTap: openProfile,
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
            menu,
        ],
      ),
    ),
      );
    });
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
