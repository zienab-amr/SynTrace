import 'package:flutter_test/flutter_test.dart';
import 'package:syntrace/features/chat/data/jira_write/jira_execution_ledger.dart';
import 'package:syntrace/features/chat/data/jira_write/jira_execution_policy.dart';
import 'package:syntrace/features/chat/data/jira_write/jira_execution_state.dart';
import 'package:syntrace/features/chat/data/jira_write/jira_execution_step_request.dart';

void main() {
  final fingerprint = List.filled(64, 'A').join();
  final now = DateTime.utc(2026, 12, 8, 10);
  final expires = now.add(const Duration(minutes: 10));

  JiraExecutionLedger ledger(
    List<String> states, {
    bool historical = false,
    bool executionEnabled = false,
  }) {
    final aggregate = JiraExecutionState.aggregate(states);

    return JiraExecutionLedger.fromJson(
      {
        'contractVersion': 1,
        'previewId': 'preview',
        'projectId': 'project',
        'projectKey': 'SYNT',
        'revision': 3,
        'historicalOnly': historical,
        'state': 'staged',
        'persisted': true,
        'executionEnabled': executionEnabled,
        'executed': aggregate == 'succeeded',
        'executionState': aggregate,
        'planFingerprint': historical ? null : fingerprint,
        'steps': [
          for (var i = 0; i < states.length; i++)
            {
              'stepIndex': i,
              'actionIndex': i,
              'operation': 'comment',
              'issueKey': historical ? null : 'SYNT-120',
              'parentStepIndex': null,
              'state': states[i],
              'createdAtUtc': '2026-12-08T09:00:00Z',
              'attemptStartedAtUtc': states[i] == 'pending'
                  ? null
                  : '2026-12-08T09:01:00Z',
              'completedAtUtc': states[i] == 'succeeded'
                  ? '2026-12-08T09:02:00Z'
                  : null,
              'resultIssueKey': null,
              'resultCommentId': null,
              'httpStatus': null,
              'recoveryEligible': false,
            },
        ],
      },
      expectedPreviewId: 'preview',
      expectedProjectId: 'project',
      expectedRevision: 3,
    );
  }

  bool eligible(
    List<String> states,
    int index, {
    bool historical = false,
    DateTime? expiry,
  }) => JiraExecutionPolicy.isEligibleStep(
    ledger: ledger(states, historical: historical),
    stepIndex: index,
    expiresAtUtc: expiry ?? expires,
    now: now,
  );

  test('serializes only allowed execution fields', () {
    final request = JiraExecutionStepRequest(
      expectedRevision: 3,
      stepIndex: 0,
      planFingerprint: fingerprint,
    );

    expect(request.toJson(), {
      'expectedRevision': 3,
      'planFingerprint': fingerprint,
    });
  });

  test('rejects invalid revision', () {
    expect(
      () => JiraExecutionStepRequest(
        expectedRevision: 1,
        stepIndex: 0,
        planFingerprint: fingerprint,
      ),
      throwsFormatException,
    );
  });

  test('rejects invalid step index', () {
    expect(
      () => JiraExecutionStepRequest(
        expectedRevision: 3,
        stepIndex: 20,
        planFingerprint: fingerprint,
      ),
      throwsFormatException,
    );
  });

  test('rejects malformed fingerprint', () {
    expect(
      () => JiraExecutionStepRequest(
        expectedRevision: 3,
        stepIndex: 0,
        planFingerprint: 'invalid',
      ),
      throwsFormatException,
    );
  });

  test('rejects lowercase fingerprint', () {
    expect(
      () => JiraExecutionStepRequest(
        expectedRevision: 3,
        stepIndex: 0,
        planFingerprint: fingerprint.toLowerCase(),
      ),
      throwsFormatException,
    );
  });

  test('first pending step is structurally eligible', () {
    expect(eligible(['pending', 'pending'], 0), isTrue);
  });

  test('next pending step requires previous success', () {
    expect(eligible(['succeeded', 'pending'], 1), isTrue);
    expect(eligible(['pending', 'pending'], 1), isFalse);
  });

  for (final state in [
    'claimed',
    'sending',
    'succeeded',
    'rejected',
    'notSent',
    'unknown',
  ]) {
    test('$state cannot be executed again', () {
      expect(eligible([state], 0), isFalse);
    });
  }

  test('unknown preceding outcome blocks later steps', () {
    expect(eligible(['unknown', 'pending'], 1), isFalse);
  });

  test('unexpected later outcome blocks execution', () {
    expect(eligible(['pending', 'succeeded'], 0), isFalse);
  });

  test('historical ledger cannot execute', () {
    expect(eligible(['pending'], 0, historical: true), isFalse);
  });

  test('expired confirmation cannot execute', () {
    expect(eligible(['pending'], 0, expiry: now), isFalse);
  });

  test('backend Staging gate remains authoritative', () {
    expect(
      JiraExecutionPolicy.canExecute(
        ledger: ledger(['pending']),
        stepIndex: 0,
        expiresAtUtc: expires,
        now: now,
        explicitlyConfirmed: true,
        hasCurrentAuthorization: true,
      ),
      isFalse,
    );
    expect(
      JiraExecutionPolicy.canExecute(
        ledger: ledger(['pending'], executionEnabled: true),
        stepIndex: 0,
        expiresAtUtc: expires,
        now: now,
        explicitlyConfirmed: true,
        hasCurrentAuthorization: true,
      ),
      isTrue,
    );
  });
}
