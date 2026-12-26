/// Matches the Sprint 5 assistant contract. Resource-level authorization
/// remains the responsibility of the backend.
abstract final class AssistantPermissionPolicy {
  static const redactedContent =
      'Content is unavailable under your current permissions.';

  static bool canAsk(bool Function(String) allows, {bool existing = false}) =>
      allows('Assistant.Use') &&
      allows('Projects.Read') &&
      (!existing || canReadHistory(allows));

  static bool canReadHistory(bool Function(String) allows) =>
      allows('Assistant.ReadHistory');

  static bool canDeleteHistory(bool Function(String) allows) =>
      canReadHistory(allows) && allows('Assistant.DeleteHistory');

  static bool canOpen(bool Function(String) allows) =>
      canAsk(allows) || canReadHistory(allows);

  static bool isRedacted(Object? value) => value == redactedContent;
}
