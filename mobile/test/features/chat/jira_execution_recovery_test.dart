import 'package:flutter_test/flutter_test.dart';
import 'package:syntrace/features/chat/data/jira_write/jira_execution_ledger.dart';
import 'package:syntrace/features/chat/data/jira_write/jira_execution_recovery.dart';

void main() {
  Map<String, dynamic> recovery(
    String observation, {
    bool executionEnabled = false,
  }) => {
    'contractVersion': 1,
    'previewId': 'preview',
    'revision': 3,
    'stepIndex': 0,
    'observation': observation,
    'executionEnabled': executionEnabled,
  };

  JiraExecutionRecovery parseRecovery(Map<String, dynamic> json) =>
      JiraExecutionRecovery.fromJson(
        json,
        expectedPreviewId: 'preview',
        expectedRevision: 3,
        expectedStepIndex: 0,
      );

  for (final observation in JiraExecutionRecovery.observations) {
    test('supports recovery observation $observation', () {
      final result = parseRecovery(recovery(observation));

      expect(result.observation, observation);
      expect(result.executionEnabled, isFalse);
      expect(result.message, isNotEmpty);
    });
  }

  test('rejects unsupported recovery observation', () {
    expect(() => parseRecovery(recovery('unexpected')), throwsFormatException);
  });

  test('rejects recovery with incorrect revision', () {
    expect(
      () => parseRecovery(recovery('noChange')..['revision'] = 4),
      throwsFormatException,
    );
  });

  test('rejects recovery with incorrect step index', () {
    expect(
      () => parseRecovery(recovery('noChange')..['stepIndex'] = 1),
      throwsFormatException,
    );
  });

  test('rejects recovery with incorrect preview scope', () {
    expect(
      () => parseRecovery(
        recovery('noChange')..['previewId'] = 'another-preview',
      ),
      throwsFormatException,
    );
  });

  test('accepts the server-enabled Staging gate', () {
    expect(
      parseRecovery(recovery('noChange', executionEnabled: true)).executionEnabled,
      isTrue,
    );
  });

  Map<String, dynamic> ledger({
    bool historicalOnly = true,
    bool recoveryEligible = true,
  }) => {
    'contractVersion': 1,
    'previewId': 'preview',
    'projectId': 'project',
    'projectKey': 'SYNT',
    'revision': 3,
    'historicalOnly': historicalOnly,
    'state': 'staged',
    'persisted': true,
    'executionEnabled': false,
    'executed': false,
    'executionState': 'inProgress',
    'planFingerprint': historicalOnly ? null : 'fingerprint',
    'steps': [
      {
        'stepIndex': 0,
        'actionIndex': 0,
        'operation': 'comment',
        'issueKey': historicalOnly ? null : 'SYNT-120',
        'parentStepIndex': null,
        'state': 'sending',
        'createdAtUtc': '2026-12-07T20:00:00Z',
        'attemptStartedAtUtc': '2026-12-07T20:01:00Z',
        'completedAtUtc': null,
        'resultIssueKey': null,
        'resultCommentId': null,
        'httpStatus': null,
        'recoveryEligible': recoveryEligible,
      },
    ],
  };

  JiraExecutionLedger parseLedger(Map<String, dynamic> json) =>
      JiraExecutionLedger.fromJson(
        json,
        expectedPreviewId: 'preview',
        expectedProjectId: 'project',
        expectedRevision: 3,
      );

  test('historical staged ledger accepts redacted fingerprint', () {
    final result = parseLedger(ledger());

    expect(result.historicalOnly, isTrue);
    expect(result.isStaged, isTrue);
    expect(result.planFingerprint, isNull);
    expect(result.steps.first.step.issueKey, isNull);
  });

  test('supports server recovery eligibility', () {
    expect(parseLedger(ledger()).steps.first.recoveryEligible, isTrue);
  });

  test('supports attempts not eligible for recovery', () {
    expect(
      parseLedger(ledger(recoveryEligible: false)).steps.first.recoveryEligible,
      isFalse,
    );
  });

  test('normal staged ledger requires fingerprint', () {
    final data = ledger(historicalOnly: false)..['planFingerprint'] = null;

    expect(() => parseLedger(data), throwsFormatException);
  });

  test('historical ledger rejects exposed identifiers', () {
    final data = ledger();
    data['steps'][0]['issueKey'] = 'SYNT-120';

    expect(() => parseLedger(data), throwsFormatException);
  });

  test('historical ledger rejects exposed fingerprint', () {
    final data = ledger()..['planFingerprint'] = 'fingerprint';

    expect(() => parseLedger(data), throwsFormatException);
  });

  test('rejects invalid historical flag', () {
    expect(
      () => parseLedger(ledger()..['historicalOnly'] = 'true'),
      throwsFormatException,
    );
  });

  test('rejects recovery eligibility for pending step', () {
    final data = ledger()..['executionState'] = 'notStarted';

    data['steps'][0]['state'] = 'pending';
    data['steps'][0]['attemptStartedAtUtc'] = null;

    expect(() => parseLedger(data), throwsFormatException);
  });
}
