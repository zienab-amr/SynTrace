import 'package:flutter_test/flutter_test.dart';
import 'package:syntrace/core/permissions/management_permission_policy.dart';

void main() {
  test('employee creation requires create and role picker access', () {
    expect(
      ManagementPermissionPolicy.canCreateEmployee(
        {'Employees.Create'}.contains,
      ),
      isFalse,
    );
    expect(
      ManagementPermissionPolicy.canCreateEmployee(
        {'Employees.Create', 'Roles.Read'}.contains,
      ),
      isTrue,
    );
  });
  test('employee assignment requires assign and role picker access', () {
    expect(
      ManagementPermissionPolicy.canAssignRoles(
        {'Employees.AssignRoles'}.contains,
      ),
      isFalse,
    );
    expect(
      ManagementPermissionPolicy.canAssignRoles(
        {'Employees.AssignRoles', 'Roles.Read'}.contains,
      ),
      isTrue,
    );
  });
  test('employee read does not imply delete or create', () {
    final grants = {'Employees.Read'};
    expect(
      ManagementPermissionPolicy.canDeleteEmployee(grants.contains),
      isFalse,
    );
    expect(
      ManagementPermissionPolicy.canCreateEmployee(grants.contains),
      isFalse,
    );
    expect(ManagementPermissionPolicy.canAssignRoles(grants.contains), isFalse);
  });
  test('role read does not imply write access', () {
    final grants = {'Roles.Read'};
    expect(ManagementPermissionPolicy.canReadRoles(grants.contains), isTrue);
    expect(ManagementPermissionPolicy.canCreateRole(grants.contains), isFalse);
    expect(ManagementPermissionPolicy.canUpdateRole(grants.contains), isFalse);
    expect(ManagementPermissionPolicy.canDeleteRole(grants.contains), isFalse);
    expect(
      ManagementPermissionPolicy.canManageRolePermissions(grants.contains),
      isFalse,
    );
  });
  test('role create and manage grants are independent', () {
    final grants = {'Roles.Create'};
    expect(ManagementPermissionPolicy.canCreateRole(grants.contains), isTrue);
    expect(
      ManagementPermissionPolicy.canManageRolePermissions(grants.contains),
      isFalse,
    );
  });
  test('missing effective grants deny all management', () {
    final grants = <String>{};
    expect(
      ManagementPermissionPolicy.canDeleteEmployee(grants.contains),
      isFalse,
    );
    expect(ManagementPermissionPolicy.canDeleteRole(grants.contains), isFalse);
  });
}
