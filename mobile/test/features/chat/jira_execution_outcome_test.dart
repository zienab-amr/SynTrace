import 'package:flutter_test/flutter_test.dart';
import 'package:syntrace/features/chat/data/jira_write/jira_execution_ledger.dart';

void main() {
  Map<String, dynamic> step(int index, String state) => {
    'stepIndex': index,
    'actionIndex': index,
    'operation': 'comment',
    'issueKey': 'SYNT-120',
    'parentStepIndex': null,
    'state': state,
    'createdAtUtc': '2026-12-07T20:00:00Z',
    'attemptStartedAtUtc': state == 'pending' ? null : '2026-12-07T20:01:00Z',
    'completedAtUtc': state == 'succeeded' ? '2026-12-07T20:02:00Z' : null,
    'resultIssueKey': null,
    'resultCommentId': state == 'succeeded' ? 'comment-1' : null,
    'httpStatus': state == 'succeeded' ? 201 : null,
  };

  Map<String, dynamic> payload(
    List<String> states,
    String overall, {
    bool executed = false,
  }) => {
    'contractVersion': 1,
    'previewId': 'preview',
    'projectId': 'project',
    'projectKey': 'SYNT',
    'revision': 3,
    'state': 'staged',
    'persisted': true,
    'executionEnabled': false,
    'executed': executed,
    'executionState': overall,
    'planFingerprint': 'server-fingerprint',
    'steps': [for (var i = 0; i < states.length; i++) step(i, states[i])],
  };

  JiraExecutionLedger parse(Map<String, dynamic> json) =>
      JiraExecutionLedger.fromJson(
        json,
        expectedPreviewId: 'preview',
        expectedProjectId: 'project',
        expectedRevision: 3,
      );

  test('unknown requires reconciliation', () {
    final ledger = parse(payload(['unknown'], 'requiresReconciliation'));

    expect(ledger.requiresReconciliation, isTrue);
    expect(ledger.unknownCount, 1);
    expect(ledger.executed, isFalse);
  });

  test('unknown overrides active attempts', () {
    final ledger = parse(
      payload(['sending', 'unknown'], 'requiresReconciliation'),
    );

    expect(ledger.requiresReconciliation, isTrue);
  });

  test('sending means in progress', () {
    expect(
      parse(payload(['sending'], 'inProgress')).executionState,
      'inProgress',
    );
  });

  test('claimed means in progress', () {
    expect(
      parse(payload(['claimed'], 'inProgress')).executionState,
      'inProgress',
    );
  });

  test('partial success is not complete execution', () {
    final ledger = parse(
      payload(['succeeded', 'pending'], 'partiallySucceeded'),
    );

    expect(ledger.executed, isFalse);
    expect(ledger.succeededCount, 1);
  });

  test('all succeeded permits executed true', () {
    final ledger = parse(payload(['succeeded'], 'succeeded', executed: true));

    expect(ledger.executed, isTrue);
    expect(ledger.steps.first.resultCommentId, 'comment-1');
  });

  test('rejects false success claims', () {
    expect(
      () => parse(payload(['pending'], 'notStarted', executed: true)),
      throwsFormatException,
    );
  });

  test('rejects inconsistent aggregate status', () {
    expect(() => parse(payload(['unknown'], 'stopped')), throwsFormatException);
  });

  test('rejected state stops execution', () {
    expect(parse(payload(['rejected'], 'stopped')).executionState, 'stopped');
  });

  test('notSent state stops execution', () {
    expect(parse(payload(['notSent'], 'stopped')).executionState, 'stopped');
  });
}
