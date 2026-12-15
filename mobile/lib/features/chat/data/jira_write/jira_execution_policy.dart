import 'jira_execution_ledger.dart';
import 'jira_execution_step_request.dart';

class JiraExecutionPolicy {
  JiraExecutionPolicy._();

  // Remains closed until the backend security release is approved.
  static const bool releaseApproved = false;

  static bool isEligibleStep({
    required JiraExecutionLedger ledger,
    required int stepIndex,
    required DateTime expiresAtUtc,
    required DateTime now,
  }) {
    if (!ledger.isStaged ||
        ledger.historicalOnly ||
        !expiresAtUtc.isAfter(now) ||
        ledger.requiresReconciliation ||
        stepIndex < 0 ||
        stepIndex >= ledger.steps.length ||
        ledger.steps[stepIndex].state != 'pending') {
      return false;
    }

    if (ledger.steps
        .take(stepIndex)
        .any((entry) => entry.state != 'succeeded')) {
      return false;
    }

    if (ledger.steps
        .skip(stepIndex + 1)
        .any((entry) => entry.state != 'pending')) {
      return false;
    }

    final fingerprint = ledger.planFingerprint;

    if (fingerprint == null) return false;

    try {
      JiraExecutionStepRequest(
        expectedRevision: ledger.revision,
        stepIndex: stepIndex,
        planFingerprint: fingerprint,
      );

      return true;
    } on FormatException {
      return false;
    }
  }

  static bool canExecute({
    required JiraExecutionLedger ledger,
    required int stepIndex,
    required DateTime expiresAtUtc,
    required DateTime now,
    required bool explicitlyConfirmed,
    required bool hasCurrentAuthorization,
  }) =>
      releaseApproved &&
      ledger.executionEnabled &&
      explicitlyConfirmed &&
      hasCurrentAuthorization &&
      isEligibleStep(
        ledger: ledger,
        stepIndex: stepIndex,
        expiresAtUtc: expiresAtUtc,
        now: now,
      );
}
