import 'package:flutter_test/flutter_test.dart';
import 'package:syntrace/core/permissions/project_permission_policy.dart';

void main() {
  test('project wizard requires creation and client picker read access', () {
    expect(
      ProjectPermissionPolicy.canCreateProject({'Projects.Create'}.contains),
      isFalse,
    );
    expect(
      ProjectPermissionPolicy.canCreateProject({'Clients.Read'}.contains),
      isFalse,
    );
    expect(
      ProjectPermissionPolicy.canCreateProject(
        {'Projects.Create', 'Clients.Read'}.contains,
      ),
      isTrue,
    );
  });
  test('project read or create does not grant update', () {
    expect(
      ProjectPermissionPolicy.canUpdateProject(
        {'Projects.Read', 'Projects.Create'}.contains,
      ),
      isFalse,
    );
    expect(
      ProjectPermissionPolicy.canUpdateProject({'Projects.Update'}.contains),
      isTrue,
    );
  });
  test('client creation and update are independent', () {
    expect(
      ProjectPermissionPolicy.canCreateClient({'Clients.Update'}.contains),
      isFalse,
    );
    expect(
      ProjectPermissionPolicy.canUpdateClient({'Clients.Create'}.contains),
      isFalse,
    );
    expect(
      ProjectPermissionPolicy.canCreateClient({'Clients.Create'}.contains),
      isTrue,
    );
    expect(
      ProjectPermissionPolicy.canUpdateClient({'Clients.Update'}.contains),
      isTrue,
    );
  });
  test('client read is not inferred from project read', () {
    expect(
      ProjectPermissionPolicy.canReadClients({'Projects.Read'}.contains),
      isFalse,
    );
    expect(
      ProjectPermissionPolicy.canReadClients({'Clients.Read'}.contains),
      isTrue,
    );
  });
  test('team picker also requires employee directory access', () {
    expect(
      ProjectPermissionPolicy.canSelectMembers(
        {'Projects.ManageMembers'}.contains,
      ),
      isFalse,
    );
    expect(
      ProjectPermissionPolicy.canManageMembers(
        {'Projects.ManageMembers'}.contains,
      ),
      isTrue,
    );
    expect(
      ProjectPermissionPolicy.canSelectMembers(
        {'Projects.ManageMembers', 'Employees.Read'}.contains,
      ),
      isTrue,
    );
  });
  test(
    'integration mapping is independent of project creation and each other',
    () {
      final grants = {'Projects.Create', 'Jira.ManageProjectMapping'};
      expect(ProjectPermissionPolicy.canMapJira(grants.contains), isTrue);
      expect(ProjectPermissionPolicy.canMapGitHub(grants.contains), isFalse);
      expect(
        ProjectPermissionPolicy.canMapGitHub(
          {'GitHub.ManageBindings'}.contains,
        ),
        isTrue,
      );
    },
  );
}
