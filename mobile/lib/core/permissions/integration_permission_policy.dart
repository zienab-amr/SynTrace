class IntegrationPermissionPolicy {
  IntegrationPermissionPolicy._();

  static bool canConnect(
    String provider, {
    required bool company,
    required bool Function(String) allows,
  }) => allows(
    '$provider.${company ? 'ManageCompanyConnection' : 'ConnectPersonal'}',
  );

  static bool canDisconnect(
    String provider, {
    required bool company,
    required bool Function(String) allows,
  }) => !company || allows('$provider.ManageCompanyConnection');

  static bool canReadActivity(bool Function(String) allows) =>
      allows('GitHub.ReadActivity');
  static bool canBind(bool Function(String) allows) =>
      allows('GitHub.ManageBindings');
  static bool canSync(bool Function(String) allows) => allows('GitHub.Sync');
  static bool canReadJiraSync(bool Function(String) allows) =>
      allows('Jira.Sync');
}
