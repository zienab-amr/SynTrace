import 'package:dio/dio.dart';
import 'package:syntrace/core/cache/cache_session_guard.dart';
import 'package:syntrace/core/network/api_client.dart';
import 'package:syntrace/core/network/api_endpoints.dart';
import 'permission_snapshot.dart';

class PermissionRepository {
  Future<PermissionSnapshot> load({
    required CacheSessionGuard guard,
    required CancelToken cancelToken,
  }) async {
    guard.ensureValid();
    final response = await ApiClient.instance.get(
      ApiEndpoints.currentPermissions,
      options: Options(
        extra: {'auth_generation': guard.generation, 'allow_retry': false},
      ),
      cancelToken: cancelToken,
    );
    guard.ensureValid();
    if (response.statusCode != 200) {
      throw StateError('Permission request was not confirmed.');
    }
    final snapshot = PermissionSnapshot.fromJson(response.data);
    if (!snapshot.belongsTo(
      companyId: guard.scope.tenantId,
      employeeId: guard.scope.userId,
    )) {
      throw const FormatException('Permission identity mismatch.');
    }
    return snapshot;
  }
}
