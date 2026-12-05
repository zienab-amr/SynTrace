import 'package:flutter_test/flutter_test.dart';
import 'package:syntrace/core/permissions/permission_snapshot.dart';
import 'package:syntrace/core/permissions/permission_state.dart';

Map<String, Object> snapshotJson({bool admin = false}) => {
  'companyId': 'test-company',
  'employeeId': 'test-employee',
  'isCompanyAdmin': admin,
  'roles': [
    {'id': 'test-role', 'name': 'Test role'},
  ],
  'permissions': ['Projects.Read'],
  'revision': List.filled(64, 'A').join(),
};

void main() {
  test('prefers manager field and never grants implicit access', () {
    final snapshot = PermissionSnapshot.fromJson(
      snapshotJson(admin: true)..['isCompanyManager'] = false,
    );
    expect(snapshot.isCompanyManager, isFalse);
    final manager = PermissionSnapshot.fromJson(
      snapshotJson()
        ..remove('isCompanyAdmin')
        ..['isCompanyManager'] = true,
    );
    expect(manager.isCompanyManager, isTrue);
    expect(manager.allows('Projects.Create'), isFalse);
  });
  test('only grants returned by the server are allowed', () {
    final snapshot = PermissionSnapshot.fromJson(snapshotJson(admin: true));
    expect(snapshot.allows('Projects.Read'), isTrue);
    expect(snapshot.allows('Projects.Create'), isFalse);
    expect(snapshot.allows('projects.read'), isFalse);
    expect(snapshot.isCompanyAdmin, isTrue);
  });
  test('identity must match both company and employee', () {
    final snapshot = PermissionSnapshot.fromJson(snapshotJson());
    expect(
      snapshot.belongsTo(
        companyId: 'test-company',
        employeeId: 'test-employee',
      ),
      isTrue,
    );
    expect(
      snapshot.belongsTo(companyId: 'other', employeeId: 'test-employee'),
      isFalse,
    );
    expect(
      snapshot.belongsTo(companyId: 'test-company', employeeId: 'other'),
      isFalse,
    );
  });
  test('reject malformed revision, permissions and missing fields', () {
    expect(
      () =>
          PermissionSnapshot.fromJson(snapshotJson()..['revision'] = 'invalid'),
      throwsFormatException,
    );
    expect(
      () => PermissionSnapshot.fromJson(snapshotJson()..['permissions'] = [42]),
      throwsFormatException,
    );
    expect(
      () =>
          PermissionSnapshot.fromJson(snapshotJson()..remove('isCompanyAdmin')),
      throwsFormatException,
    );
  });
  test('permissions cannot be modified locally', () {
    final snapshot = PermissionSnapshot.fromJson(snapshotJson());
    expect(
      () => snapshot.permissions.add('Projects.Create'),
      throwsUnsupportedError,
    );
  });
  test('unavailable, signed-out and loading states deny access', () {
    for (final state in [
      const PermissionState.unavailable(),
      const PermissionState.signedOut(),
      const PermissionState.loading(),
    ]) {
      expect(state.allows('Projects.Read'), isFalse);
      expect(state.isCompanyAdmin, isFalse);
    }
  });
}
