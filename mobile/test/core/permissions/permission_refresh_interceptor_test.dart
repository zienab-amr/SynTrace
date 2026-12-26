import 'dart:async';
import 'dart:typed_data';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syntrace/core/network/interceptors/permission_refresh_interceptor.dart';

class _Adapter implements HttpClientAdapter {
  final started = Completer<void>();
  final reply = Completer<ResponseBody>();
  int count = 0;
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) {
    count++;
    if (!started.isCompleted) started.complete();
    return reply.future;
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  test('old authorized response is rejected after access changes', () async {
    var epoch = 1;
    var refreshes = 0;
    final adapter = _Adapter();
    final dio = Dio(
      BaseOptions(baseUrl: 'https://example.test', validateStatus: (_) => true),
    );
    dio.httpClientAdapter = adapter;
    dio.interceptors.add(
      PermissionRefreshInterceptor(
        onRefreshRequired: (_) => refreshes++,
        epoch: () => epoch,
      ),
    );
    addTearDown(() => dio.close(force: true));
    final response = dio.get(
      '/api/projects',
      options: Options(extra: {'authorization_epoch': 1}),
    );
    final assertion = expectLater(
      response,
      throwsA(
        isA<DioException>().having(
          (e) => e.type,
          'type',
          DioExceptionType.cancel,
        ),
      ),
    );
    await adapter.started.future;
    epoch = 2;
    adapter.reply.complete(ResponseBody.fromString('{}', 200));
    await assertion;
    expect(refreshes, 0);
    expect(adapter.count, 1);
  });
  test('403 is returned unchanged and triggers one hint, no replay', () async {
    var refreshes = 0;
    final adapter = _Adapter();
    final dio = Dio(
      BaseOptions(baseUrl: 'https://example.test', validateStatus: (_) => true),
    );
    dio.httpClientAdapter = adapter;
    dio.interceptors.add(
      PermissionRefreshInterceptor(
        onRefreshRequired: (_) => refreshes++,
        epoch: () => 1,
      ),
    );
    addTearDown(() => dio.close(force: true));
    final pending = dio.put(
      '/api/roles/role/permissions',
      options: Options(
        headers: {'Authorization': 'Bearer test-token'},
        extra: {'auth_generation': 1, 'authorization_epoch': 1},
      ),
    );
    await adapter.started.future;
    adapter.reply.complete(ResponseBody.fromString('{}', 403));
    expect((await pending).statusCode, 403);
    expect(refreshes, 1);
    expect(adapter.count, 1);
  });
  test('request from old access epoch never reaches adapter', () async {
    final adapter = _Adapter();
    final dio = Dio(BaseOptions(baseUrl: 'https://example.test'));
    dio.httpClientAdapter = adapter;
    dio.interceptors.add(
      PermissionRefreshInterceptor(onRefreshRequired: (_) {}, epoch: () => 2),
    );
    addTearDown(() => dio.close(force: true));
    await expectLater(
      dio.get(
        '/api/projects',
        options: Options(extra: {'authorization_epoch': 1}),
      ),
      throwsA(isA<DioException>()),
    );
    expect(adapter.count, 0);
  });
}
