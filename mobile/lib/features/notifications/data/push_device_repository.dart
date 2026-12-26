import 'package:flutter/foundation.dart';
import 'package:dio/dio.dart';
import 'package:syntrace/core/cache/cache_session.dart';
import 'package:syntrace/core/network/api_client.dart';
import 'package:syntrace/core/permissions/permission_runtime.dart';

class PushDeviceRepository {
  static const path = '/notifications/devices';

  final _api = ApiClient.instance;

  bool _valid(int generation) =>
      !CacheSession.instance.isBlocked &&
      CacheSession.instance.generation == generation;

  void _verify(int generation, {bool requirePermission = true}) {
    if (!_valid(generation) ||
        (requirePermission &&
            !PermissionRuntime.instance.cubit.allows('Notifications.Read'))) {
      throw StateError('Push registration access changed.');
    }
  }

  Future<bool> isEnabled({
    required int generation,
    CancelToken? cancelToken,
  }) async {
    _verify(generation);

    final response = await _api.get(
      '$path/status',
      cancelToken: cancelToken,
      options: Options(extra: {'auth_generation': generation}),
    );

    _verify(generation);

    final data = response.data;

    if (kDebugMode) {
      debugPrint(
        '[FCM-QA] API response '
        '${response.requestOptions.method} '
        'HTTP=${response.statusCode} '
        'shape=${data.runtimeType} '
        'hasEnabled=${data is Map && data.containsKey('enabled')} '
        'hasDeviceId=${data is Map && data.containsKey('deviceId')}',
      );
    }

    if (response.statusCode != 200 ||
        data is! Map ||
        data['enabled'] is! bool) {
      throw StateError('Push notification status unavailable.');
    }

    return data['enabled'] as bool;
  }

  Future<String> register({
    required String token,
    required String platform,
    required String refreshToken,
    required int generation,
    CancelToken? cancelToken,
  }) async {
    _verify(generation);

    if (!const {'android', 'ios'}.contains(platform)) {
      throw ArgumentError('Unsupported push platform.');
    }

    final response = await _api.post(
      path,
      data: {
        'token': token,
        'platform': platform,
        'refreshToken': refreshToken,
      },
      options: Options(extra: {'auth_generation': generation}),
      cancelToken: cancelToken,
    );

    _verify(generation);

    final data = response.data;

    if (kDebugMode) {
      debugPrint(
        '[FCM-QA] API response '
        '${response.requestOptions.method} '
        'HTTP=${response.statusCode} '
        'shape=${data.runtimeType} '
        'hasEnabled=${data is Map && data.containsKey('enabled')} '
        'hasDeviceId=${data is Map && data.containsKey('deviceId')}',
      );
    }

    if (response.statusCode != 200 ||
        data is! Map ||
        data['deviceId'] is! String ||
        (data['deviceId'] as String).isEmpty) {
      throw StateError('Device registration unavailable.');
    }

    return data['deviceId'] as String;
  }

  Future<void> unregister({
    required String deviceId,
    required int generation,
    CancelToken? cancelToken,
  }) async {
    // Owner cleanup is allowed even after Notifications.Read is revoked.
    _verify(generation, requirePermission: false);

    final response = await _api.delete(
      '$path/${Uri.encodeComponent(deviceId)}',
      options: Options(extra: {'auth_generation': generation}),
      cancelToken: cancelToken,
    );

    _verify(generation, requirePermission: false);

    if (response.statusCode != 204) {
      throw StateError('Device cleanup unavailable.');
    }
  }
}
