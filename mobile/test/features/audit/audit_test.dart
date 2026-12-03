import 'dart:async';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syntrace/core/cache/cache_scope.dart';
import 'package:syntrace/core/cache/cache_session.dart';
import 'package:syntrace/core/cache/cache_session_guard.dart';
import 'package:syntrace/core/models/user_model.dart';
import 'package:syntrace/core/permissions/permission_cubit.dart';
import 'package:syntrace/core/permissions/permission_snapshot.dart';
import 'package:syntrace/core/permissions/permission_state.dart';
import 'package:syntrace/core/permissions/permission_route_policy.dart';
import 'package:syntrace/core/router/routes.dart';
import 'package:syntrace/core/services/current_user_service.dart';
import 'package:syntrace/features/audit/data/audit_entry.dart';
import 'package:syntrace/features/audit/data/audit_repository.dart';
import 'package:syntrace/features/audit/presentation/cubit/audit_cubit.dart';

Map<String, Object?> row(int id) => {
  'id': id,
  'employeeId': 'actor',
  'operation': 'Authorization.RolePermissionsChanged',
  'statusCode': 200,
  'occurredAtUtc': '2026-12-02T12:00:00Z',
  'targetType': 'Role',
  'targetId': 'target-role',
  'details': {
    'module': 'Projects',
    'added': ['Projects.Read'],
    'removed': ['Projects.Update'],
  },
};

class _Permissions extends PermissionCubit {
  void grant() {
    final guard = CacheSessionGuard.capture(CacheScope.fromCurrentUser()!);
    emit(
      PermissionState.ready(
        PermissionSnapshot.fromJson({
          'companyId': guard.scope.tenantId,
          'employeeId': guard.scope.userId,
          'isCompanyAdmin': true,
          'roles': <Object>[],
          'permissions': ['Audit.Read'],
          'revision': List.filled(64, 'a').join(),
        }),
        guard,
      ),
    );
  }

  void revoke() => emit(const PermissionState.loading());
}

class _Repository extends AuditRepository {
  _Repository(this.pending);
  final Completer<AuditPage> pending;
  int calls = 0;
  CancelToken? token;
  @override
  Future<AuditPage> load({
    required CacheSessionGuard guard,
    required PermissionState access,
    required CancelToken cancelToken,
    int? beforeId,
  }) {
    calls++;
    token = cancelToken;
    return pending.future;
  }
}

void main() {
  test('legacy audit entry supports nullable change fields', () {
    final entry = AuditEntry.fromJson({
      ...row(5),
      'targetType': null,
      'targetId': null,
      'details': null,
    });
    expect(entry.targetId, isNull);
    expect(entry.details, isNull);
    expect(entry.employeeId, 'actor');
  });
  test('role permission changes distinguish actor and target', () {
    final entry = AuditEntry.fromJson(row(5));
    expect(entry.employeeId, 'actor');
    expect(entry.targetId, 'target-role');
    expect(entry.details!.module, 'Projects');
    expect(entry.changeType, 'Permission keys');
    expect(entry.details!.added, ['Projects.Read']);
    expect(entry.details!.removed, ['Projects.Update']);
  });
  test('employee role changes display role IDs rather than permissions', () {
    final entry = AuditEntry.fromJson({
      ...row(4),
      'operation': 'Authorization.EmployeeRolesChanged',
      'targetType': 'Employee',
      'details': {
        'module': null,
        'added': ['role-1'],
        'removed': [],
      },
    });
    expect(entry.changeType, 'Role IDs');
    expect(entry.details!.module, isNull);
  });
  test('pagination validates server cursor and decreasing IDs', () {
    final page = AuditPage.fromJson({
      'items': [row(5), row(4)],
      'nextBeforeId': 4,
    }, beforeId: 6);
    expect(page.nextBeforeId, 4);
    expect(
      () => AuditPage.fromJson({
        'items': [row(5)],
        'nextBeforeId': 6,
      }, beforeId: 6),
      throwsFormatException,
    );
    expect(
      () => AuditPage.fromJson({
        'items': [row(5), row(5)],
        'nextBeforeId': null,
      }),
      throwsFormatException,
    );
  });
  test('audit route requires an explicit Audit.Read grant', () {
    expect(
      PermissionRoutePolicy.canOpen(AppRoutes.audit, (_) => false),
      isFalse,
    );
    expect(
      PermissionRoutePolicy.canOpen(
        AppRoutes.audit,
        (key) => key == 'Audit.Read',
      ),
      isTrue,
    );
  });
  group('AuditCubit authorization', () {
    final session = CacheSession.instance;
    final user = CurrentUserService.instance;
    late _Permissions permissions;
    late _Repository repository;
    late AuditCubit cubit;
    late Completer<AuditPage> pending;
    setUp(() {
      session.invalidate();
      user.userNotifier.value = null;
      session.activate();
      user.userNotifier.value = const UserModel(
        id: 'test-user',
        name: 'Test',
        email: 'test@example.test',
        role: UserRole.developer,
        roleNames: ['Developer'],
        tenantId: 'test-tenant',
      );
      permissions = _Permissions();
      pending = Completer<AuditPage>();
      repository = _Repository(pending);
      cubit = AuditCubit(repository: repository, permissions: permissions);
    });
    tearDown(() async {
      await cubit.close();
      await permissions.close();
      session.invalidate();
      user.userNotifier.value = null;
    });
    test('unverified permission never calls the repository', () async {
      await cubit.refresh();
      expect(repository.calls, 0);
      expect(cubit.state.status, AuditStatus.restricted);
    });
    test('revocation cancels requests and rejects late records', () async {
      permissions.grant();
      await Future<void>.delayed(Duration.zero);
      final operation = cubit.refresh();
      expect(repository.calls, 1);
      permissions.revoke();
      await Future<void>.delayed(Duration.zero);
      expect(repository.token!.isCancelled, isTrue);
      pending.complete(AuditPage(items: [AuditEntry.fromJson(row(5))]));
      await operation;
      expect(cubit.state.status, AuditStatus.restricted);
      expect(cubit.state.items, isEmpty);
    });
    test('verified records are cleared on access revocation', () async {
      permissions.grant();
      await Future<void>.delayed(Duration.zero);
      final operation = cubit.refresh();
      pending.complete(AuditPage(items: [AuditEntry.fromJson(row(5))]));
      await operation;
      expect(cubit.state.items.length, 1);
      permissions.revoke();
      await Future<void>.delayed(Duration.zero);
      expect(cubit.state.items, isEmpty);
      expect(cubit.state.status, AuditStatus.restricted);
    });
  });
}
