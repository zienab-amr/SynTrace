import 'package:flutter_test/flutter_test.dart';
import 'package:syntrace/features/role/data/models/role_permissions.dart';

Map<String, Object> permission(String key, {bool reserved = false}) => {
  'key': key,
  'label': key,
  'requiresCompanyAdmin': reserved,
  'assignable': !reserved,
};
Map<String, Object> catalog() => {
  'modules': [
    {
      'module': 'Projects',
      'permissions': [
        permission('Projects.Read'),
        permission('Projects.ManageMembers', reserved: true),
      ],
    },
    {
      'module': 'Meetings',
      'permissions': [permission('Meetings.ReadApproved')],
    },
  ],
};
Map<String, Object> snapshot() => {
  'roleId': 'role-1',
  'roleName': 'Member',
  'permissions': ['Projects.Read', 'Meetings.ReadApproved'],
  'revision': List.filled(64, 'A').join(),
};
void main() {
  test('catalog exposes assignable keys but not reserved grants', () {
    final data = RolePermissionCatalog.fromJson(catalog());
    expect(data.modules.first.assignableKeys, {'Projects.Read'});
  });
  test(
    'module replacement includes exact revision and only requested module',
    () {
      final data = RolePermissionCatalog.fromJson(catalog());
      final role = RolePermissionSnapshot.fromJson(
        snapshot(),
        roleId: 'role-1',
      );
      expect(role.moduleReplacement(data.modules.first, {}), {
        'mode': 'Module',
        'module': 'Projects',
        'permissions': <String>[],
        'revision': role.revision,
      });
      expect(role.permissions, {'Projects.Read', 'Meetings.ReadApproved'});
    },
  );
  test('reserved permission cannot be included', () {
    final data = RolePermissionCatalog.fromJson(catalog());
    final role = RolePermissionSnapshot.fromJson(snapshot(), roleId: 'role-1');
    expect(
      () => role.moduleReplacement(data.modules.first, {
        'Projects.ManageMembers',
      }),
      throwsFormatException,
    );
  });
  test('out of module permission cannot be included', () {
    final data = RolePermissionCatalog.fromJson(catalog());
    final role = RolePermissionSnapshot.fromJson(snapshot(), roleId: 'role-1');
    expect(
      () =>
          role.moduleReplacement(data.modules.first, {'Meetings.ReadApproved'}),
      throwsFormatException,
    );
  });
  test('snapshot rejects mismatched role id and malformed revision', () {
    expect(
      () => RolePermissionSnapshot.fromJson(snapshot(), roleId: 'role-2'),
      throwsFormatException,
    );
    expect(
      () => RolePermissionSnapshot.fromJson({
        ...snapshot(),
        'revision': 'bad',
      }, roleId: 'role-1'),
      throwsFormatException,
    );
  });
  test('catalog rejects contradictory admin-only permission metadata', () {
    expect(
      () => RolePermissionDefinition.fromJson({
        ...permission('Roles.ManagePermissions', reserved: true),
        'assignable': true,
      }),
      throwsFormatException,
    );
  });
}
