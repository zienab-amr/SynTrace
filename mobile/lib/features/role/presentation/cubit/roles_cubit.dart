import 'package:syntrace/core/permissions/management_permission_policy.dart';
import 'package:syntrace/core/permissions/permission_runtime.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:syntrace/core/cache/cache_scope.dart';
import 'package:syntrace/core/cache/cache_session_guard.dart';
import 'package:syntrace/core/services/current_user_service.dart';
import 'package:syntrace/core/network/api_response.dart';
import '../../data/roles_repository.dart';
import 'roles_state.dart';

class RolesCubit extends Cubit<RolesState> {
  final RolesRepository _repository = RolesRepository();
  CacheSessionGuard? _guard;
  bool _busy = false;

  RolesCubit() : super(RolesInitial()) {
    final scope = CacheScope.fromCurrentUser();
    if (scope != null) {
      try {
        _guard = CacheSessionGuard.capture(scope);
      } catch (_) {}
    }
    CurrentUserService.instance.userNotifier.addListener(_sessionChanged);
  }

  bool get canManage =>
      !isClosed &&
      _guard?.isValid == true &&
      ManagementPermissionPolicy.canReadRoles(
        PermissionRuntime.instance.cubit.allows,
      );

  bool get canCreate =>
      canManage &&
      ManagementPermissionPolicy.canCreateRole(
        PermissionRuntime.instance.cubit.allows,
      );
  bool get canUpdate =>
      canManage &&
      ManagementPermissionPolicy.canUpdateRole(
        PermissionRuntime.instance.cubit.allows,
      );
  bool get canDelete =>
      canManage &&
      ManagementPermissionPolicy.canDeleteRole(
        PermissionRuntime.instance.cubit.allows,
      );
  bool get canEditPermissions =>
      canManage &&
      ManagementPermissionPolicy.canManageRolePermissions(
        PermissionRuntime.instance.cubit.allows,
      );

  void _sessionChanged() {
    if (canManage) return;
    _guard = null;
    if (!isClosed) emit(RolesError('Session changed or access revoked.'));
  }

  bool _begin() {
    if (isClosed || _busy) return false;
    if (!canManage) {
      emit(RolesError('Role read access required. Reopen this page.'));
      return false;
    }
    _busy = true;
    emit(RolesLoading());
    return true;
  }

  Future<void> fetchRoles() async {
    if (!_begin()) return;
    try {
      await _load();
    } finally {
      _busy = false;
    }
  }

  Future<void> _load() async {
    final response = await _repository.getAllRoles();
    if (!canManage) return;
    if (response.success && response.data != null) {
      emit(RolesLoaded(response.data!));
    } else {
      emit(RolesError(response.message));
    }
  }

  Future<void> _mutate(Future<ApiResponse<dynamic>> Function() action) async {
    if (!_begin()) return;
    try {
      final response = await action();
      if (!canManage) return;
      if (response.success) {
        emit(RolesActionSuccess(response.message));
        await _load();
      } else {
        emit(RolesError(response.message));
        // Display the actual error, then reload the authoritative role list.
        // Never replay the mutation; access failures must not reveal stale data.
        if (response.statusCode != 401 &&
            response.statusCode != 403 &&
            canManage) {
          await _load();
        }
      }
    } finally {
      _busy = false;
    }
  }

  Future<void> createRole(String name, String description) => canCreate
      ? _mutate(() => _repository.createRole(name, description))
      : Future<void>.value();

  Future<void> updateRole(String id, String name, [String description = '']) =>
      canUpdate
      ? _mutate(() => _repository.updateRole(id, name, description))
      : Future<void>.value();

  Future<void> deleteRole(String id) => canDelete
      ? _mutate(() => _repository.deleteRole(id))
      : Future<void>.value();

  @override
  Future<void> close() {
    CurrentUserService.instance.userNotifier.removeListener(_sessionChanged);
    _guard = null;
    return super.close();
  }
}
