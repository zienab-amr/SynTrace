import 'package:syntrace/shared/widgets/design_system/workspace_motion.dart';
import 'package:syntrace/shared/widgets/layouts/project_workflow_screen.dart';
import 'package:material_ui/material_ui.dart';
import 'package:dio/dio.dart';
import 'package:go_router/go_router.dart';
import 'package:syntrace/core/permissions/permission_runtime.dart';
import 'package:syntrace/core/router/routes.dart';
import 'package:syntrace/features/projects/data/projects_repository.dart';
import 'package:syntrace/core/services/current_user_service.dart';
import 'package:syntrace/core/cache/cache_scope.dart';
import 'package:syntrace/core/cache/cache_session_guard.dart';
import 'package:syntrace/features/employees/data/models/employee_model.dart';
import 'package:syntrace/features/profile/data/profile_data_service.dart';
import 'package:syntrace/shared/widgets/layouts/app_page_scaffold.dart';

class EmployeeProfileScreen extends StatefulWidget {
  final String employeeId;
  const EmployeeProfileScreen({super.key, required this.employeeId});
  @override
  State<EmployeeProfileScreen> createState() => _EmployeeProfileScreenState();
}

class _EmployeeProfileScreenState extends State<EmployeeProfileScreen> {
  late Future<({EmployeeModel employee, bool cached})> _future;
  CacheSessionGuard? _guard;
  CancelToken? _membership;
  String? _result;
  String? _projectId;

  Future<void> _checkAssignment() async {
    if (_membership != null || _guard?.isValid != true) return;
    final permissions = PermissionRuntime.instance.cubit;
    final access = permissions.state;
    final employeeId = widget.employeeId;
    bool valid() => mounted && widget.employeeId == employeeId &&
        _guard?.isValid == true && identical(access, permissions.state) &&
        access.allows('Projects.Read') && access.allows('Employees.Read');
    if (!valid()) return;
    final project = await chooseWorkspaceProject(context);
    if (!valid() || project == null) return;
    final token = CancelToken();
    setState(() {
      _membership = token;
      _projectId = null;
      _result = null;
    });
    try {
      final members = await ProjectsRepository().getProjectMembers(
        project.id, cancelToken: token,
      );
      if (!valid() || token.isCancelled) return;
      final member = members.where((m) => m.employeeId == employeeId).firstOrNull;
      setState(() {
        _projectId = project.id;
        _result = '${project.name} · ${member?.role.label ?? "Not assigned"}';
      });
    } catch (_) {
      if (valid() && !token.isCancelled) {
        setState(() => _result = 'Unable to verify membership. Try again.');
      }
    } finally {
      if (mounted && identical(token, _membership)) {
        setState(() => _membership = null);
      }
    }
  }

  void _load() {
    _membership?.cancel();
    _membership = null;
    _projectId = null;
    _result = null;
    final scope = CacheScope.fromCurrentUser();
    _guard = scope == null ? null : CacheSessionGuard.capture(scope);
    _future = ProfileDataService.getProfileData(widget.employeeId);
  }

  @override
  void initState() {
    super.initState();
    CurrentUserService.instance.userNotifier.addListener(_sessionChanged);
    _load();
  }

  void _sessionChanged() {
    if (mounted && _guard?.isValid != true) setState(() {});
  }

  @override
  void dispose() {
    _membership?.cancel();
    CurrentUserService.instance.userNotifier.removeListener(_sessionChanged);
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant EmployeeProfileScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.employeeId != widget.employeeId) _load();
  }

  @override
  Widget build(BuildContext context) => AppPageScaffold(
    title: 'Employee Profile',
    maxContentWidth: 820,
    scrollable: true,
    showBackButton: true,
    child: FutureBuilder<({EmployeeModel employee, bool cached})>(
      future: _future,
      builder: (context, snapshot) {
        if (_guard?.isValid != true) {
          return const Center(
            child: Text('Session unavailable. Reopen this page.'),
          );
        }
        if (snapshot.connectionState == ConnectionState.waiting) {
          return const Center(child: CircularProgressIndicator());
        }
        if (_guard?.isValid != true || snapshot.hasError || !snapshot.hasData) {
          return Column(
            children: [
              const Text('Profile unavailable'),
              TextButton(
                onPressed: () => setState(_load),
                child: const Text('Retry'),
              ),
            ],
          );
        }
        final employee = snapshot.data!.employee;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            WorkspaceBanner(
              caption: snapshot.data!.cached ? 'Saved data · Read only' : null,
              mark: Text(employee.initials),
              title: employee.fullName,
              description: employee.email,
            ),
            const SizedBox(height: 12),
            Card(
              child: Column(
                children: [
                  if (employee.phoneNumber?.isNotEmpty == true) ...[
                    ListTile(
                      leading: const Icon(Icons.phone_outlined),
                      title: const Text('Phone'),
                      subtitle: SelectableText(employee.phoneNumber!),
                    ),
                    const Divider(height: 1),
                  ],
                  ListTile(
                    leading: const Icon(Icons.shield_outlined),
                    title: const Text('Workspace roles'),
                    subtitle: Text(employee.role),
                  ),
                ],
              ),
            ),
            if (!snapshot.data!.cached) ...[
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  if (PermissionRuntime.instance.cubit.allows('Projects.Read'))
                    OutlinedButton.icon(
                      onPressed: _membership == null ? _checkAssignment : null,
                      icon: const Icon(Icons.folder_outlined),
                      label: const Text('Check project assignment'),
                    ),
                  if (PermissionRuntime.instance.cubit.allows('Audit.Read'))
                    OutlinedButton.icon(
                      onPressed: () => context.push(AppRoutes.audit, extra: employee.id),
                      icon: const Icon(Icons.history_rounded),
                      label: const Text('View audit activity'),
                    ),
                ],
              ),
              if (_membership != null) const LinearProgressIndicator(),
              if (_result != null)
                WorkspaceArrival(
                  child: Card(
                    child: ListTile(
                      title: Text(_result!),
                      trailing: _projectId == null ? null : const Icon(Icons.chevron_right),
                      onTap: _projectId == null ? null : () {
                        if (_guard?.isValid != true ||
                            !PermissionRuntime.instance.cubit.allows('Projects.Read')) {
                          return;
                        }
                        context.push(AppRoutes.projectDetailsById(Uri.encodeComponent(_projectId!)));
                      },
                    ),
                  ),
                ),
            ],
          ],
        );
      },
    ),
  );
}
