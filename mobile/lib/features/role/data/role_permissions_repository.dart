import 'package:dio/dio.dart';
import 'package:syntrace/core/cache/cache_scope.dart';
import 'package:syntrace/core/cache/cache_session_guard.dart';
import 'package:syntrace/core/network/api_client.dart';
import 'package:syntrace/core/permissions/permission_runtime.dart';
import 'models/role_permissions.dart';

class RolePermissionsFailure implements Exception {
  final int? status;
  const RolePermissionsFailure(this.status);
  String get message => switch (status) {
    400 => 'The server rejected these permissions. Reload the role.',
    401 => 'Session expired. Sign in again.',
    403 => 'You no longer have permission to manage role grants.',
    404 => 'Role not found. Refresh the role list.',
    409 =>
      'Another administrator changed this role. Latest grants must be reviewed before saving again.',
    _ => 'The request could not be confirmed. Reload before making changes.',
  };
}

class RolePermissionsRepository {
  final CacheSessionGuard _guard;
  RolePermissionsRepository._(this._guard);

  factory RolePermissionsRepository.forCurrentSession() {
    final scope = CacheScope.fromCurrentUser();
    if (scope == null) throw const RolePermissionsFailure(401);
    final repo = RolePermissionsRepository._(CacheSessionGuard.capture(scope));
    repo._ensureAllowed();
    return repo;
  }

  bool get canManage =>
      _guard.isValid &&
      PermissionRuntime.instance.cubit.allows('Roles.ManagePermissions');

  void _ensureAllowed() {
    if (!canManage) throw const RolePermissionsFailure(403);
  }

  Options get _options => Options(
    extra: {'auth_generation': _guard.generation, 'allow_retry': false},
  );
  String _path(String roleId) =>
      '/roles/${Uri.encodeComponent(roleId)}/permissions';

  Future<T> _request<T>(
    Future<Response> Function() call,
    T Function(Object?) parse,
  ) async {
    _ensureAllowed();
    try {
      final response = await call();
      _guard.ensureValid();
      if (response.statusCode != 200) {
        throw RolePermissionsFailure(response.statusCode);
      }
      _ensureAllowed();
      return parse(response.data);
    } on DioException catch (error) {
      throw RolePermissionsFailure(error.response?.statusCode);
    }
  }

  Future<RolePermissionCatalog> catalog() => _request(
    () => ApiClient.instance.get('/permissions/catalog', options: _options),
    RolePermissionCatalog.fromJson,
  );

  Future<RolePermissionSnapshot> load(String roleId) => _request(
    () => ApiClient.instance.get(_path(roleId), options: _options),
    (raw) => RolePermissionSnapshot.fromJson(raw, roleId: roleId),
  );

  Future<RolePermissionSnapshot> saveModule(
    RolePermissionSnapshot snapshot,
    RolePermissionModule module,
    Set<String> selected,
  ) => _request(
    () => ApiClient.instance.put(
      _path(snapshot.roleId),
      data: snapshot.moduleReplacement(module, selected),
      options: _options,
    ),
    (raw) => RolePermissionSnapshot.fromJson(raw, roleId: snapshot.roleId),
  );
}
