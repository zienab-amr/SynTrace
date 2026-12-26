import 'package:dio/dio.dart';
import 'package:syntrace/core/cache/cache_session_guard.dart';
import 'package:syntrace/core/network/api_client.dart';
import 'package:syntrace/core/network/api_endpoints.dart';
import 'package:syntrace/core/permissions/permission_cubit.dart';
import 'package:syntrace/core/permissions/permission_runtime.dart';
import 'package:syntrace/core/permissions/permission_state.dart';
import 'audit_entry.dart';

class AuditRepository {
  AuditRepository({PermissionCubit? permissions})
    : _permissions = permissions ?? PermissionRuntime.instance.cubit;
  final PermissionCubit _permissions;

  Future<AuditPage> load({
    required CacheSessionGuard guard,
    required PermissionState access,
    required CancelToken cancelToken,
    int? beforeId,
  }) async {
    void verify() {
      guard.ensureValid();
      final snapshot = access.snapshot;
      if (!identical(_permissions.state, access) ||
          snapshot == null ||
          !snapshot.allows('Audit.Read') ||
          !snapshot.belongsTo(
            companyId: guard.scope.tenantId,
            employeeId: guard.scope.userId,
          ) ||
          cancelToken.isCancelled) {
        throw StateError('Audit access is unavailable.');
      }
    }

    verify();
    final response = await ApiClient.instance.get(
      ApiEndpoints.auditLogs,
      queryParameters: {'limit': 30, 'beforeId': ?beforeId},
      options: Options(
        extra: {'auth_generation': guard.generation, 'allow_retry': false},
      ),
      cancelToken: cancelToken,
    );
    verify();
    if (response.statusCode != 200) {
      throw DioException.badResponse(
        statusCode: response.statusCode ?? 500,
        requestOptions: response.requestOptions,
        response: response,
      );
    }
    return AuditPage.fromJson(response.data, beforeId: beforeId);
  }
}
