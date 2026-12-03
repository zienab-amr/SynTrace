/// UI requirements include permissions for the related role-picker reads.
class ManagementPermissionPolicy {
  ManagementPermissionPolicy._();
  static bool canCreateEmployee(bool Function(String) allows) =>
      allows('Employees.Create') && allows('Roles.Read');
  static bool canAssignRoles(bool Function(String) allows) =>
      allows('Employees.AssignRoles') && allows('Roles.Read');
  static bool canDeleteEmployee(bool Function(String) allows) =>
      allows('Employees.Delete');
  static bool canReadRoles(bool Function(String) allows) =>
      allows('Roles.Read');
  static bool canCreateRole(bool Function(String) allows) =>
      allows('Roles.Create');
  static bool canUpdateRole(bool Function(String) allows) =>
      allows('Roles.Update');
  static bool canDeleteRole(bool Function(String) allows) =>
      allows('Roles.Delete');
  static bool canManageRolePermissions(bool Function(String) allows) =>
      allows('Roles.ManagePermissions');
}
