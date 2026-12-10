import 'package:syntrace/core/permissions/permission_runtime.dart';
import 'package:dio/dio.dart';
import 'package:syntrace/core/cache/cache_scope.dart';
import 'package:syntrace/core/cache/cache_session_guard.dart';
import 'package:syntrace/core/cache/cache_service.dart';
import 'package:syntrace/core/sync/services/connectivity_service.dart';
import 'package:syntrace/core/network/api_client.dart';
import 'package:syntrace/core/network/api_endpoints.dart';
import 'package:syntrace/core/network/api_response.dart';
import 'models/role_model.dart';
import 'models/reserved_role_name.dart';
import 'package:syntrace/core/network/models/api_problem_details.dart';

class RolesRepository {
  final ApiClient _apiClient = ApiClient.instance;

  Future<ApiResponse<dynamic>> _mutate(
    String permission,
    Future<Response<dynamic>> Function(Options options) request,
  ) async {
    try {
      final scope = CacheScope.fromCurrentUser();
      if (scope == null ||
          !PermissionRuntime.instance.cubit.allows(permission)) {
        return ApiResponse.failure(message: 'Permission required.');
      }
      final guard = CacheSessionGuard.capture(scope);
      if (!await ConnectivityService().hasNetworkConnection()) {
        return ApiResponse.failure(message: 'Connection required.');
      }
      guard.ensureValid();
      if (!PermissionRuntime.instance.cubit.allows(permission)) {
        return ApiResponse.failure(
          message: 'Permission required.',
          statusCode: 403,
        );
      }
      final response = await request(_options(guard));
      guard.ensureValid();
      final status = response.statusCode ?? 0;
      if (status < 200 || status >= 300) {
        return ApiResponse.failure(
          message: _statusMessage(status, response.data),
          statusCode: status,
        );
      }
      if (CacheService.instance.isInitialized) {
        await CacheService.instance.repository.invalidateType(
          scope: scope,
          resourceType: 'employees',
        );
      }
      guard.ensureValid();
      return ApiResponse.success(
        data: true,
        message: 'Role operation completed successfully.',
      );
    } on DioException catch (error) {
      return ApiResponse.failure(
        message: _errorMessage(error),
        statusCode: error.response?.statusCode ?? 0,
      );
    } catch (_) {
      return ApiResponse.failure(
        message: 'Request failed. Refresh before retrying.',
      );
    }
  }

  Options _options(CacheSessionGuard guard) => Options(
    extra: {'auth_generation': guard.generation, 'allow_retry': false},
  );

  String _errorMessage(DioException error) =>
      _statusMessage(error.response?.statusCode, error.response?.data);

  String _statusMessage(int? status, [Object? body]) {
    if (body != null && (status == 400 || status == 409)) {
      return ApiProblemDetails.fromBody(body, status: status!).message;
    }
    switch (status) {
      case 400:
        return 'Invalid role information.';
      case 401:
        return 'Your session has expired.';
      case 403:
        return 'Permission required.';
      case 404:
        return 'Role not found. Refresh the list.';
      case 409:
        final raw = body is Map
            ? (body['message'] ?? body['detail'] ?? body['title'])
            : body;
        final reason = raw is String ? raw.toLowerCase() : '';
        if (reason.contains('reassign employees')) {
          return 'This role is assigned to employees. Remove or replace their assignments first.';
        }
        if (reason.contains('reserved')) {
          return 'The Organization Manager role is reserved and cannot be deleted.';
        }
        if (reason.contains('already exists')) {
          return 'A role with this name already exists.';
        }
        return 'Role change conflicts with server rules (409). Refresh and check role assignments.';
      default:
        return 'Role request not confirmed (HTTP ${status ?? 'unknown'}). Refresh before retrying.';
    }
  }

  bool _validName(String name) =>
      name.trim().isNotEmpty && name.trim().length <= 256;
  bool _validId(String id) => id.trim().isNotEmpty && id.trim().length <= 256;

  String _meetingAccessPath(String id) =>
      '/roles/${Uri.encodeComponent(id)}/meeting-permissions';

  Future<({Set<String> available, Set<String> granted})> meetingAccess(
    String id,
  ) async {
    final scope = CacheScope.fromCurrentUser();
    if (scope == null ||
        !PermissionRuntime.instance.cubit.allows('Roles.ManagePermissions')) {
      throw const FormatException('Role management permission required.');
    }
    final guard = CacheSessionGuard.capture(scope);
    final response = await _apiClient.get(
      _meetingAccessPath(id),
      options: _options(guard),
    );
    guard.ensureValid();
    if (response.statusCode != 200) {
      throw const FormatException('Could not load meeting access.');
    }
    final body = response.data as Map;
    return (
      available: Set<String>.from(body['available'] as List),
      granted: Set<String>.from(body['permissions'] as List),
    );
  }

  Future<ApiResponse<dynamic>> saveMeetingAccess(
    String id,
    Set<String> grants,
  ) => _mutate(
    'Roles.ManagePermissions',
    (options) => _apiClient.put(
      _meetingAccessPath(id),
      data: {'permissions': grants.toList()..sort()},
      options: options,
    ),
  );

  Future<ApiResponse<dynamic>> createRole(
    String name,
    String description,
  ) async {
    if (isReservedRoleName(name)) {
      return ApiResponse.failure(
        message: 'This role name is reserved.',
        statusCode: 409,
      );
    }
    if (!_validName(name)) {
      return ApiResponse.failure(
        message: 'Enter a role name (1–256 characters).',
      );
    }
    return _mutate(
      'Roles.Create',
      (options) => _apiClient.post(
        ApiEndpoints.createRole,
        data: {'role': name.trim()},
        options: options,
      ),
    );
  }

  Future<ApiResponse<dynamic>> updateRole(
    String id,
    String name,
    String description,
  ) async {
    if (isReservedRoleName(name)) {
      return ApiResponse.failure(
        message: 'This role name is reserved.',
        statusCode: 409,
      );
    }
    if (!_validId(id) || !_validName(name)) {
      return ApiResponse.failure(message: 'Invalid role information.');
    }
    return _mutate(
      'Roles.Update',
      (options) => _apiClient.put(
        ApiEndpoints.updateRole,
        data: {'roleId': id.trim(), 'newRoleName': name.trim()},
        options: options,
      ),
    );
  }

  Future<ApiResponse<dynamic>> deleteRole(String id) async {
    if (!_validId(id)) {
      return ApiResponse.failure(message: 'Invalid role ID.');
    }
    return _mutate(
      'Roles.Delete',
      (options) => _apiClient.delete(
        ApiEndpoints.deleteRole,
        data: {'roleId': id.trim()},
        options: options,
      ),
    );
  }

  Future<ApiResponse<List<RoleModel>>> getAllRoles() async {
    try {
      final scope = CacheScope.fromCurrentUser();
      if (scope == null ||
          !PermissionRuntime.instance.cubit.allows('Roles.Read')) {
        return ApiResponse.failure(message: 'Permission required.');
      }
      final guard = CacheSessionGuard.capture(scope);
      guard.ensureValid();
      final response = await _apiClient.get(
        ApiEndpoints.allRoles,
        options: _options(guard),
      );
      guard.ensureValid();
      if (response.statusCode != 200 || response.data is! List) {
        return ApiResponse.failure(message: 'Unable to load roles.');
      }
      final roles = (response.data as List)
          .map((e) => RoleModel.fromJson(Map<String, dynamic>.from(e as Map)))
          .toList();
      final ids = <String>{};
      if (roles.any(
        (r) => r.id.trim().isEmpty || r.name.trim().isEmpty || !ids.add(r.id),
      )) {
        return ApiResponse.failure(message: 'Invalid role response.');
      }
      return ApiResponse.success(data: List<RoleModel>.unmodifiable(roles));
    } on DioException catch (error) {
      return ApiResponse.failure(message: _errorMessage(error));
    } catch (_) {
      return ApiResponse.failure(message: 'Unable to load roles.');
    }
  }
}
