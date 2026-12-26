/// Permissions for independent workspace data and background operations.
/// Resource-level access remains enforced by the API.
class WorkspacePermissionPolicy {
  WorkspacePermissionPolicy._();

  static bool canReadProjects(bool Function(String) allows) =>
      allows('Projects.Read');
  static bool canReadTeam(bool Function(String) allows) =>
      allows('Employees.Read');
  static bool canWatchProjectStatus(bool Function(String) allows) =>
      allows('Projects.Read') && allows('GitHub.ReadActivity');

  /// Unknown tasks are denied until their permissions are explicitly defined.
  static bool canSyncTask(String taskId, bool Function(String) allows) =>
      switch (taskId) {
        'clients_directory' => allows('Clients.Read'),
        'employees_directory' || 'dashboard_team_count' => canReadTeam(allows),
        'projects' => canReadProjects(allows),
        _ => false,
      };
}
