import 'package:flutter_test/flutter_test.dart';
import 'package:syntrace/features/role/data/models/role_permissions.dart';
import 'package:syntrace/features/role/data/models/role_delegation_policy.dart';

void main() {
  final permission = RolePermissionDefinition.fromJson({
    'key': 'Roles.DelegateAll',
    'label': 'Delegate',
    'description': 'High trust grant',
    'requiresCompanyAdmin': false,
    'assignable': true,
  });
  RolePermissionSnapshot role(String name) => RolePermissionSnapshot.fromJson({
    'roleId': 'r',
    'roleName': name,
    'permissions': ['Roles.DelegateAll'],
    'revision': List.filled(64, 'a').join(),
  }, roleId: 'r');
  test('description is preserved; explicit delegation required', () {
    expect(permission.description, 'High trust grant');
    final grants = {'Roles.ManagePermissions'};
    expect(
      RoleDelegationPolicy.canChange(
        permission,
        role('Member'),
        grants.contains,
      ),
      isFalse,
    );
    grants.add('Roles.DelegateAll');
    expect(
      RoleDelegationPolicy.canChange(
        permission,
        role('Member'),
        grants.contains,
      ),
      isTrue,
    );
    expect(
      RoleDelegationPolicy.canChange(
        permission,
        role('Admin'),
        grants.contains,
      ),
      isFalse,
    );
  });
  test('bulk selection preserves locked grants', () {
    expect(
      RoleDelegationPolicy.replaceEditable(
        {'locked', 'a'},
        {'a', 'b'},
        select: false,
      ),
      {'locked'},
    );
    expect(
      RoleDelegationPolicy.replaceEditable(
        {'locked', 'a'},
        {'a', 'b'},
        select: true,
      ),
      {'locked', 'a', 'b'},
    );
  });
}
