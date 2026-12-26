import 'models/employee_create_roles.dart';
import 'package:syntrace/core/permissions/permission_runtime.dart';
import 'package:dio/dio.dart';
import 'package:syntrace/core/sync/services/connectivity_service.dart';
import 'package:syntrace/core/sync/services/sync_runtime.dart';
import 'package:syntrace/core/cache/cache_service.dart';
import 'package:syntrace/core/cache/cache_policy.dart';
import 'package:syntrace/core/network/api_client.dart';
import 'package:syntrace/core/network/api_endpoints.dart';
import 'package:syntrace/core/network/api_response.dart';
import 'models/employee_model.dart';
import 'models/employee_update_request.dart';
import 'models/employee_role_set.dart';
import 'package:syntrace/core/cache/cache_scope.dart';
import 'package:syntrace/core/cache/cache_session_guard.dart';

class EmployeesRepository {
  Future<CacheSessionGuard> _prepareMutation(
    String permission, [
    String? employeeId,
  ]) async {
    final scope = CacheScope.fromCurrentUser();
    if (scope == null ||
        !PermissionRuntime.instance.cubit.allows(permission) ||
        employeeId == scope.userId) {
      throw StateError('Operation not permitted.');
    }
    final guard = CacheSessionGuard.capture(scope);
    if (!await ConnectivityService().hasNetworkConnection()) {
      throw StateError('Connection required.');
    }
    guard.ensureValid();
    if (CacheService.instance.isInitialized) {
      await CacheService.instance.repository.invalidateType(
        scope: scope,
        resourceType: 'employees',
      );
      guard.ensureValid();
      await CacheService.instance.repository.invalidate(
        scope: scope,
        resourceType: 'dashboard',
        resourceKey: 'team_members_count',
      );
    }
    guard.ensureValid();
    if (!PermissionRuntime.instance.cubit.allows(permission)) {
      throw StateError('Operation not permitted.');
    }
    return guard;
  }

  Future<void> _afterMutation(CacheSessionGuard guard) async {
    guard.ensureValid();
    if (CacheService.instance.isInitialized) {
      await CacheService.instance.repository.invalidateType(
        scope: guard.scope,
        resourceType: 'employees',
      );
      guard.ensureValid();
      await CacheService.instance.repository.invalidate(
        scope: guard.scope,
        resourceType: 'dashboard',
        resourceKey: 'team_members_count',
      );
    }
    guard.ensureValid();
    await SyncRuntime.instance.refresh();
  }

  Future<ApiResponse<List<EmployeeModel>>> getAllEmployees({
    bool allowCache = true,
    bool propagateNetworkErrors = false,
    CancelToken? cancelToken,
  }) async {
    final scope = CacheScope.fromCurrentUser();
    if (scope == null ||
        !PermissionRuntime.instance.cubit.allows('Employees.Read')) {
      return ApiResponse.failure(
        message: 'Employee read access unavailable.',
        statusCode: 403,
      );
    }
    final guard = CacheSessionGuard.capture(scope);
    try {
      final response = await ApiClient.instance.get(
        ApiEndpoints.allEmployees,
        options: Options(
          extra: {'auth_generation': guard.generation, 'allow_retry': false},
        ),

        cancelToken: cancelToken,
      );

      if (response.statusCode != 200) {
        if (guard.isValid &&
            CacheService.instance.isInitialized &&
            [401, 403].contains(response.statusCode)) {
          await CacheService.instance.repository.invalidateType(
            scope: scope,
            resourceType: 'employees',
          );
        }
        if (propagateNetworkErrors) {
          throw DioException(
            requestOptions: response.requestOptions,
            response: response,
            type: DioExceptionType.badResponse,
          );
        }
        return ApiResponse.failure(
          message: 'Failed to load employees (${response.statusCode})',
        );
      }

      guard.ensureValid();
      final data = response.data;

      final List<dynamic> list;

      if (data is List) {
        list = data;
      } else if (data is Map && data['data'] is List) {
        list = data['data'] as List;
      } else {
        return ApiResponse.failure(message: 'Invalid employees response.');
      }

      final employees = list.map((item) {
        if (item is! Map) {
          throw const FormatException('Invalid employee data.');
        }

        final employee = EmployeeModel.fromJson(
          Map<String, dynamic>.from(item),
        );

        if (employee.id.trim().isEmpty ||
            employee.companyId != scope.tenantId) {
          throw const FormatException('Missing employee ID.');
        }

        return employee;
      }).toList();

      if (CacheService.instance.isInitialized) {
        try {
          await CacheService.instance.repository.save(
            scope: scope,
            resourceType: 'employees',
            resourceKey: 'directory',
            data: employees,
            encode: (items) => items.map((e) => e.toJson()).toList(),
            policy: CachePolicy.team,
            guard: guard,
          );
        } catch (_) {}
      }
      guard.ensureValid();
      return ApiResponse.success(data: List.unmodifiable(employees));
    } on DioException catch (e) {
      if (guard.isValid && CacheService.instance.isInitialized) {
        final status = e.response?.statusCode;
        if (status == 401 || status == 403) {
          await CacheService.instance.repository.invalidateType(
            scope: scope,
            resourceType: 'employees',
          );
        } else if (allowCache &&
            (e.type == DioExceptionType.connectionError ||
                e.type == DioExceptionType.connectionTimeout ||
                e.type == DioExceptionType.receiveTimeout ||
                [502, 503, 504].contains(status))) {
          final entry = await CacheService.instance.repository
              .read<List<EmployeeModel>>(
                scope: scope,
                resourceType: 'employees',
                resourceKey: 'directory',
                decode: (json) => (json as List)
                    .map(
                      (e) => EmployeeModel.fromJson(
                        Map<String, dynamic>.from(e as Map),
                      ),
                    )
                    .toList(),
                policy: CachePolicy.team,
              );
          if (guard.isValid &&
              entry != null &&
              entry.data.every((e) => e.companyId == scope.tenantId)) {
            return ApiResponse.success(data: entry.data, message: 'cached');
          }
        }
      }
      if (propagateNetworkErrors) rethrow;
      return ApiResponse.failure(message: 'Unable to load employees.');
    } catch (_) {
      return ApiResponse.failure(message: 'Unable to load employees.');
    }
  }

  Future<ApiResponse<bool>> createEmployee({
    required String firstName,
    required String lastName,
    required String email,
    required String password,
    required String phoneNumber,
    required Set<String> roleIds,
  }) async {
    try {
      final selectedRoles = EmployeeCreateRoles.validate(roleIds);
      if (selectedRoles == null) {
        return ApiResponse.failure(
          message: 'Select one or more valid workspace roles.',
        );
      }
      final guard = await _prepareMutation('Employees.Create');
      final response = await ApiClient.instance.post(
        ApiEndpoints.createEmployee,
        options: Options(
          extra: {'auth_generation': guard.generation, 'allow_retry': false},
        ),
        data: {
          'firstName': firstName,
          'lastName': lastName,
          'email': email,
          'password': password,
          'phoneNumber': phoneNumber.trim().isEmpty ? null : phoneNumber.trim(),
          'roleIds': selectedRoles,
        },
      );

      if (response.statusCode == 200 || response.statusCode == 201) {
        guard.ensureValid();
        try {
          await _afterMutation(guard);
        } catch (_) {}
        guard.ensureValid();
        return ApiResponse.success(data: true);
      }
      return ApiResponse.failure(
        message: 'Failed to create employee (${response.statusCode})',
      );
    } catch (_) {
      return ApiResponse.failure(
        message: 'Request failed. Refresh before retrying.',
      );
    }
  }

  Future<ApiResponse<bool>> updateEmployee(
    EmployeeUpdateRequest request,
  ) async {
    try {
      final guard = await _prepareMutation(
        'Employees.Update',
        request.employeeId,
      );
      final response = await ApiClient.instance.put(
        ApiEndpoints.updateEmployee,
        data: request.toJson(),
        options: Options(
          extra: {'auth_generation': guard.generation, 'allow_retry': false},
        ),
      );
      guard.ensureValid();
      if (response.statusCode != 200 || response.data is! Map) {
        return ApiResponse.failure(
          message: 'Update not confirmed. Refresh before retrying.',
          statusCode: response.statusCode,
        );
      }
      final updated = EmployeeModel.fromJson(
        Map<String, dynamic>.from(response.data as Map),
      );
      if (updated.id != request.employeeId ||
          updated.companyId != guard.scope.tenantId) {
        return ApiResponse.failure(
          message: 'Employee identity could not be verified.',
        );
      }
      try {
        await _afterMutation(guard);
      } catch (_) {}
      guard.ensureValid();
      return ApiResponse.success(data: true);
    } catch (_) {
      return ApiResponse.failure(
        message: 'Update not confirmed. Refresh before retrying.',
      );
    }
  }

  Future<ApiResponse<bool>> deleteEmployee(String employeeId) async {
    try {
      final guard = await _prepareMutation('Employees.Delete', employeeId);
      final response = await ApiClient.instance.delete(
        ApiEndpoints.deleteEmployee,
        options: Options(
          extra: {'auth_generation': guard.generation, 'allow_retry': false},
        ),
        data: {'employeeId': employeeId},
      );

      if ((response.statusCode == 200 || response.statusCode == 204) &&
          response.data != false) {
        guard.ensureValid();
        try {
          await _afterMutation(guard);
        } catch (_) {}
        guard.ensureValid();
        return ApiResponse.success(data: true);
      }
      return ApiResponse.failure(
        message: 'Failed to delete employee (${response.statusCode})',
      );
    } catch (_) {
      return ApiResponse.failure(
        message: 'Request failed. Refresh before retrying.',
      );
    }
  }

  String _roleSetPath(String employeeId) =>
      '/employees/${Uri.encodeComponent(employeeId)}/roles';

  ApiResponse<EmployeeRoleSet> _roleSetFailure(
    int? status,
  ) => ApiResponse.failure(
    statusCode: status,
    message: switch (status) {
      401 => 'Your session has expired. Sign in again.',
      403 => 'Access denied. You cannot manage this member’s roles.',
      404 => 'Employee, role or role-management endpoint not found.',
      409 =>
        'The role set changed or the change is not allowed. Review the refreshed roles.',
      400 => 'The role selection was rejected. Review the available roles.',
      _ => 'Request not confirmed. Refresh before trying again.',
    },
  );

  Future<ApiResponse<EmployeeRoleSet>> getAssignedRoles(
    String employeeId,
  ) async {
    try {
      final scope = CacheScope.fromCurrentUser();
      if (scope == null ||
          !PermissionRuntime.instance.cubit.allows('Employees.AssignRoles') ||
          employeeId.isEmpty ||
          employeeId == scope.userId) {
        return _roleSetFailure(403);
      }
      final guard = CacheSessionGuard.capture(scope);
      final response = await ApiClient.instance.get(
        _roleSetPath(employeeId),
        options: Options(
          extra: {'auth_generation': guard.generation, 'allow_retry': false},
        ),
      );
      guard.ensureValid();
      if (response.statusCode != 200) {
        return _roleSetFailure(response.statusCode);
      }
      return ApiResponse.success(
        data: EmployeeRoleSet.fromJson(response.data, employeeId: employeeId),
      );
    } on DioException catch (e) {
      return _roleSetFailure(e.response?.statusCode);
    } catch (_) {
      return _roleSetFailure(null);
    }
  }

  Future<ApiResponse<EmployeeRoleSet>> replaceAssignedRoles(
    EmployeeRoleSet snapshot,
    Set<String> roleIds,
  ) async {
    try {
      final body = snapshot.replacementBody(roleIds);
      final guard = await _prepareMutation(
        'Employees.AssignRoles',
        snapshot.employeeId,
      );
      guard.ensureValid();
      final response = await ApiClient.instance.put(
        _roleSetPath(snapshot.employeeId),
        data: body,
        options: Options(
          extra: {'auth_generation': guard.generation, 'allow_retry': false},
        ),
      );
      guard.ensureValid();
      if (response.statusCode != 200) {
        return _roleSetFailure(response.statusCode);
      }
      final saved = EmployeeRoleSet.fromJson(
        response.data,
        employeeId: snapshot.employeeId,
      );
      try {
        await _afterMutation(guard);
      } catch (_) {}
      guard.ensureValid();
      return ApiResponse.success(data: saved);
    } on DioException catch (e) {
      return _roleSetFailure(e.response?.statusCode);
    } catch (_) {
      return _roleSetFailure(null);
    }
  }

  // Legacy operation retained for compatibility; the member editor uses the role-set API.
  Future<ApiResponse<bool>> changeRole(
    String employeeId,
    String newRole, {
    String? previousRoleId,
  }) async {
    try {
      final guard = await _prepareMutation('Employees.AssignRoles', employeeId);
      final response = await ApiClient.instance.put(
        ApiEndpoints.changeRole,
        options: Options(
          extra: {'auth_generation': guard.generation, 'allow_retry': false},
        ),
        data: {
          'employeeId': employeeId,
          'newRoleId': newRole,
          'previousRoleId': ?previousRoleId,
        },
      );

      if (response.statusCode == 200 || response.statusCode == 204) {
        guard.ensureValid();
        try {
          await _afterMutation(guard);
        } catch (_) {}
        guard.ensureValid();
        return ApiResponse.success(data: true);
      }
      return ApiResponse.failure(
        message: 'Failed to change role (${response.statusCode})',
      );
    } catch (_) {
      return ApiResponse.failure(
        message: 'Request failed. Refresh before retrying.',
      );
    }
  }
}
