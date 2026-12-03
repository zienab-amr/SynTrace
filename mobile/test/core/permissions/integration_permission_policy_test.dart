import 'package:flutter_test/flutter_test.dart';
import 'package:syntrace/core/permissions/integration_permission_policy.dart';

void main() {
  test('personal connection needs its own grant', () {
    final grants = {'GitHub.ManageCompanyConnection'};
    expect(
      IntegrationPermissionPolicy.canConnect(
        'GitHub',
        company: false,
        allows: grants.contains,
      ),
      isFalse,
    );
    expect(
      IntegrationPermissionPolicy.canConnect(
        'GitHub',
        company: true,
        allows: grants.contains,
      ),
      isTrue,
    );
  });
  test('Jira and GitHub grants are independent', () {
    final grants = {'Jira.ConnectPersonal'};
    expect(
      IntegrationPermissionPolicy.canConnect(
        'Jira',
        company: false,
        allows: grants.contains,
      ),
      isTrue,
    );
    expect(
      IntegrationPermissionPolicy.canConnect(
        'GitHub',
        company: false,
        allows: grants.contains,
      ),
      isFalse,
    );
  });
  test('personal disconnect remains available without reconnect grant', () {
    for (final provider in ['GitHub', 'Jira']) {
      expect(
        IntegrationPermissionPolicy.canDisconnect(
          provider,
          company: false,
          allows: (_) => false,
        ),
        isTrue,
      );
      expect(
        IntegrationPermissionPolicy.canDisconnect(
          provider,
          company: true,
          allows: (_) => false,
        ),
        isFalse,
      );
    }
  });
  test('read activity does not imply binding or sync', () {
    final grants = {'GitHub.ReadActivity'};
    expect(
      IntegrationPermissionPolicy.canReadActivity(grants.contains),
      isTrue,
    );
    expect(IntegrationPermissionPolicy.canBind(grants.contains), isFalse);
    expect(IntegrationPermissionPolicy.canSync(grants.contains), isFalse);
  });
  test('binding does not imply sync', () {
    final grants = {'GitHub.ManageBindings'};
    expect(IntegrationPermissionPolicy.canBind(grants.contains), isTrue);
    expect(IntegrationPermissionPolicy.canSync(grants.contains), isFalse);
  });
  test('Jira read is not Jira sync status access', () {
    expect(
      IntegrationPermissionPolicy.canReadJiraSync({'Jira.Read'}.contains),
      isFalse,
    );
    expect(
      IntegrationPermissionPolicy.canReadJiraSync({'Jira.Sync'}.contains),
      isTrue,
    );
  });
}
