/// These are UI requirements, not replacements for server resource-scope checks.
class ProjectPermissionPolicy {
  ProjectPermissionPolicy._();

  static bool canCreateProject(bool Function(String) allows) =>
      allows('Projects.Create') && allows('Clients.Read');
  static bool canUpdateProject(bool Function(String) allows) =>
      allows('Projects.Update');
  static bool canReadClients(bool Function(String) allows) =>
      allows('Clients.Read');
  static bool canCreateClient(bool Function(String) allows) =>
      allows('Clients.Create');
  static bool canUpdateClient(bool Function(String) allows) =>
      allows('Clients.Update');
  static bool canManageMembers(bool Function(String) allows) =>
      allows('Projects.ManageMembers');
  static bool canSelectMembers(bool Function(String) allows) =>
      canManageMembers(allows) && allows('Employees.Read');
  static bool canMapGitHub(bool Function(String) allows) =>
      allows('GitHub.ManageBindings');
  static bool canMapJira(bool Function(String) allows) =>
      allows('Jira.ManageProjectMapping');
}
