import 'package:dio/dio.dart';
import 'package:syntrace/core/cache/cache_session_guard.dart';
import 'package:syntrace/core/network/api_client.dart';
import 'package:syntrace/core/permissions/permission_runtime.dart';
import '../models/dashboard_statistics.dart';

class DashboardStatisticsRepository {
  Future<DashboardStatistics> load(
    CacheSessionGuard guard,
    CancelToken? token,
  ) async {
    final access = PermissionRuntime.instance.cubit.state;
    void verify() {
      guard.ensureValid();
      if (token?.isCancelled == true ||
          !identical(access, PermissionRuntime.instance.cubit.state) ||
          access.snapshot == null) {
        throw StateError('Workspace access changed.');
      }
    }

    verify();
    if (!access.allows('Dashboard.Read')) {
      return DashboardStatistics.unavailable(restricted: true);
    }
    try {
      final response = await ApiClient.instance.get(
        '/dashboard/statistics',
        cancelToken: token,
      );
      verify();
      if (response.statusCode == 403) {
        return DashboardStatistics.unavailable(restricted: true);
      }
      if (response.statusCode != 200 || response.data is! Map) {
        return DashboardStatistics.unavailable();
      }
      return DashboardStatistics.fromJson(response.data as Map);
    } catch (_) {
      verify();
      return DashboardStatistics.unavailable();
    }
  }
}
