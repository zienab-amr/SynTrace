import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syntrace/core/cache/cache_authorization_fence.dart';
import 'package:syntrace/core/cache/cache_scope.dart';
import 'package:syntrace/core/cache/cache_session.dart';
import 'package:syntrace/core/cache/cache_session_guard.dart';
import 'package:syntrace/core/models/user_model.dart';
import 'package:syntrace/core/network/api_client.dart';
import 'package:syntrace/core/permissions/permission_runtime.dart';
import 'package:syntrace/core/permissions/permission_state.dart';
import 'package:syntrace/core/services/current_user_service.dart';
import 'package:syntrace/features/live_meetings/data/repositories/live_meeting_repository.dart';
import 'package:syntrace/features/live_meetings/presentation/controllers/meeting_access_controller.dart';
import 'package:syntrace/features/live_meetings/presentation/cubit/meeting_intelligence_controller.dart';

class _PermissionsAdapter implements HttpClientAdapter {
  List<String> permissions = const ['Projects.Read', 'Meetings.ReadApproved'];
  String revision = List.filled(64, 'a').join();

  @override
  void close({bool force = false}) {}

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    return ResponseBody.fromString(
      jsonEncode({
        'companyId': 't-1',
        'employeeId': 'u-1',
        'roles': <Object>[],
        'isCompanyManager': false,
        'permissions': permissions,
        'revision': revision,
      }),
      200,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const secureStorageChannel = MethodChannel(
    'plugins.it_nomads.com/flutter_secure_storage',
  );
  const connectivityChannel = MethodChannel(
    'dev.fluttercommunity.plus/connectivity',
  );
  late _PermissionsAdapter adapter;
  late HttpClientAdapter originalAdapter;

  setUp(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(secureStorageChannel, (call) async {
          if (call.method == 'read') {
            final key = (call.arguments as Map?)?['key'];
            if (key == 'auth_token') return 'test-token';
            if (key == 'tenant_id') return 't-1';
          }
          return null;
        });
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          connectivityChannel,
          (call) async => ['wifi'],
        );

    adapter = _PermissionsAdapter();
    final api = ApiClient.instance;
    api.init();
    originalAdapter = api.dio.httpClientAdapter;
    api.dio.httpClientAdapter = adapter;

    CurrentUserService.instance.userNotifier.value = const UserModel(
      id: 'u-1',
      name: 'Demo User',
      email: 'demo@syntrace.test',
      tenantId: 't-1',
      role: UserRole.admin,
    );
    CacheSession.instance.activate();
    CacheAuthorizationFence.instance
      ..enable()
      ..reset();
    PermissionRuntime.instance.initialize();
    await PermissionRuntime.instance.refresh();
  });

  tearDown(() {
    ApiClient.instance.dio.httpClientAdapter = originalAdapter;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(secureStorageChannel, null);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(connectivityChannel, null);
    CacheSession.instance.invalidate();
    CurrentUserService.instance.userNotifier.value = null;
  });

  test(
    'production refresh(revalidateResources: true) rotates fence but MeetingAccessController recovers fresh repository',
    () async {
      final access = MeetingAccessController();
      final oldRepo = LiveMeetingRepository();
      addTearDown(oldRepo.dispose);

      final oldGuard = CacheSessionGuard.capture(
        const CacheScope(tenantId: 't-1', userId: 'u-1'),
      );
      expect(oldGuard.isValid, isTrue);
      expect(oldRepo.isCurrent, isTrue);

      final epochBefore = CacheAuthorizationFence.instance.epoch;

      // Exact production path reported in live QA:
      // PermissionRuntime.refresh() -> revalidateResources: true -> _fence.suspend(revoke: true)
      await PermissionRuntime.instance.refresh();

      expect(CacheAuthorizationFence.instance.epoch, greaterThan(epochBefore));
      expect(oldGuard.isValid, isFalse);
      expect(oldRepo.isCurrent, isFalse);

      // Safe meeting-specific recovery yields a new valid repository for the same authorized session.
      final recovered = await access.recover();
      expect(recovered, isNotNull);
      expect(recovered!.isCurrent, isTrue);
      recovered.dispose();
    },
  );

  test(
    'actual permission revocation blocks MeetingAccessController recovery',
    () async {
      final access = MeetingAccessController();
      expect(access.canReadMeetings, isTrue);

      adapter.permissions = const [
        'Projects.Read',
      ]; // Meeting permissions revoked
      adapter.revision = List.filled(64, 'b').join();
      await PermissionRuntime.instance.refresh();

      expect(
        PermissionRuntime.instance.cubit.state.status,
        PermissionStatus.ready,
      );
      expect(access.canReadMeetings, isFalse);
      expect(await access.recover(), isNull);
    },
  );

  test(
    'logout invalidates session and blocks MeetingAccessController recovery immediately',
    () async {
      final access = MeetingAccessController();
      expect(access.sameSession, isTrue);

      CacheSession.instance.invalidate();
      expect(access.sameSession, isFalse);
      expect(await access.recover(), isNull);
    },
  );

  test(
    'MeetingIntelligenceController survives replaceRepository after fence rotation',
    () async {
      final oldRepo = LiveMeetingRepository();
      final controller = MeetingIntelligenceController(
        meetingId: 'm-1',
        repository: oldRepo,
      );
      addTearDown(controller.dispose);

      await PermissionRuntime.instance.refresh();
      expect(oldRepo.isCurrent, isFalse);

      final freshRepo = LiveMeetingRepository();
      controller.replaceRepository(freshRepo);
      expect(controller.isCurrent, isTrue);
      expect(
        controller.error,
        isNot('Meeting access changed. Reopen the meeting.'),
      );
    },
  );
}
