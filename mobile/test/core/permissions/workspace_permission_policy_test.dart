import 'package:flutter_test/flutter_test.dart';
import 'package:syntrace/core/permissions/workspace_permission_policy.dart';

void main() {
  test('no grants deny both independent dashboard sections', () {
    final grants = <String>{};
    expect(WorkspacePermissionPolicy.canReadProjects(grants.contains), isFalse);
    expect(WorkspacePermissionPolicy.canReadTeam(grants.contains), isFalse);
  });
  test('project access does not imply team access', () {
    final grants = {'Projects.Read'};
    expect(WorkspacePermissionPolicy.canReadProjects(grants.contains), isTrue);
    expect(WorkspacePermissionPolicy.canReadTeam(grants.contains), isFalse);
  });
  test('employee read grants team access independently of projects', () {
    final grants = {'Employees.Read'};
    expect(WorkspacePermissionPolicy.canReadTeam(grants.contains), isTrue);
    expect(WorkspacePermissionPolicy.canReadProjects(grants.contains), isFalse);
  });
  test(
    'project status subscriptions require both project and activity access',
    () {
      final grants = {'Projects.Read'};
      expect(
        WorkspacePermissionPolicy.canWatchProjectStatus(grants.contains),
        isFalse,
      );
      grants.add('GitHub.ReadActivity');
      expect(
        WorkspacePermissionPolicy.canWatchProjectStatus(grants.contains),
        isTrue,
      );
      grants.remove('Projects.Read');
      expect(
        WorkspacePermissionPolicy.canWatchProjectStatus(grants.contains),
        isFalse,
      );
    },
  );
  test('each sync task uses its own read permission', () {
    final grants = {'Clients.Read', 'Employees.Read'};
    expect(
      WorkspacePermissionPolicy.canSyncTask(
        'clients_directory',
        grants.contains,
      ),
      isTrue,
    );
    expect(
      WorkspacePermissionPolicy.canSyncTask(
        'employees_directory',
        grants.contains,
      ),
      isTrue,
    );
    expect(
      WorkspacePermissionPolicy.canSyncTask(
        'dashboard_team_count',
        grants.contains,
      ),
      isTrue,
    );
    expect(
      WorkspacePermissionPolicy.canSyncTask('projects', grants.contains),
      isFalse,
    );
  });
  test('permission revocation and unknown task IDs fail closed', () {
    final grants = {'Projects.Read', 'Clients.Read'};
    expect(
      WorkspacePermissionPolicy.canSyncTask('projects', grants.contains),
      isTrue,
    );
    grants.remove('Projects.Read');
    expect(
      WorkspacePermissionPolicy.canSyncTask('projects', grants.contains),
      isFalse,
    );
    expect(
      WorkspacePermissionPolicy.canSyncTask(
        'unregistered_feature',
        grants.contains,
      ),
      isFalse,
    );
  });
}
