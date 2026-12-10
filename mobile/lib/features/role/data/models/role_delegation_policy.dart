import 'role_permissions.dart';

class RoleDelegationPolicy {
  RoleDelegationPolicy._();
  static const recoveryKeys = {
    'Roles.ManagePermissions',
    'Roles.DelegateAll',
    'Roles.Create',
    'Employees.Create',
    'Employees.AssignRoles',
  };

  static bool canChange(
    RolePermissionDefinition permission,
    RolePermissionSnapshot role,
    bool Function(String) allows,
  ) {
    if (!permission.assignable || !allows('Roles.ManagePermissions')) {
      return false;
    }
    if (role.roleName?.trim().toLowerCase() == 'admin' &&
        recoveryKeys.contains(permission.key) &&
        role.permissions.contains(permission.key)) {
      return false;
    }
    return allows('Roles.DelegateAll') || allows(permission.key);
  }

  static Set<String> replaceEditable(
    Set<String> current,
    Set<String> editable, {
    required bool select,
  }) => {...current.difference(editable), if (select) ...editable};
}
