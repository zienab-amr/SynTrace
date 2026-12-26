import 'package:dio/dio.dart';
import 'package:syntrace/core/cache/cache_authorization_fence.dart';

class PermissionRefreshInterceptor extends Interceptor {
  PermissionRefreshInterceptor({
    required this.onRefreshRequired,
    int Function()? epoch,
  }) : _epoch = epoch ?? (() => CacheAuthorizationFence.instance.epoch);
  final int Function() _epoch;

  bool _stale(RequestOptions request) {
    final captured = request.extra['authorization_epoch'];
    return captured is int && captured != _epoch();
  }

  DioException _revoked(RequestOptions request) => DioException(
    requestOptions: request,
    type: DioExceptionType.cancel,
    message: 'Access changed; refresh before continuing.',
  );

  @override
  void onRequest(RequestOptions options, RequestInterceptorHandler handler) {
    if (_stale(options)) {
      handler.reject(_revoked(options));
      return;
    }
    handler.next(options);
  }

  final void Function(int generation) onRefreshRequired;

  void _observe(Response<dynamic>? response) {
    if (response?.statusCode != 403) return;
    final request = response!.requestOptions;
    if (request.uri.path.toLowerCase().endsWith('/permissions/me')) return;
    final generation = request.extra['auth_generation'];
    final auth = request.headers['Authorization'];
    if (generation is! int || auth is! String || !auth.startsWith('Bearer ')) {
      return;
    }
    // The server sends X-SynTrace-Permissions-Refresh: required on authenticated
    // 403s. The status is a safe fallback when browser CORS hides that header.
    // Do not retry, transform, or suppress the original response.
    onRefreshRequired(generation);
  }

  @override
  void onResponse(Response response, ResponseInterceptorHandler handler) {
    if (_stale(response.requestOptions)) {
      handler.reject(_revoked(response.requestOptions));
      return;
    }
    _observe(response);
    handler.next(response);
  }

  @override
  void onError(DioException err, ErrorInterceptorHandler handler) {
    if (_stale(err.requestOptions)) {
      handler.next(_revoked(err.requestOptions));
      return;
    }
    _observe(err.response);
    handler.next(err);
  }
}
