import 'package:flutter_test/flutter_test.dart';
import 'package:syntrace/features/chat/data/jira_write/jira_execution_state.dart';

void main() {
  test('empty ledger is not started', () {
    expect(JiraExecutionState.aggregate([]), 'notStarted');
  });

  test('pending ledger is not started', () {
    expect(JiraExecutionState.aggregate(['pending']), 'notStarted');
  });

  test('claimed step means in progress', () {
    expect(JiraExecutionState.aggregate(['claimed', 'pending']), 'inProgress');
  });

  test('sending step means in progress', () {
    expect(JiraExecutionState.aggregate(['sending']), 'inProgress');
  });

  test('all steps must succeed', () {
    expect(
      JiraExecutionState.aggregate(['succeeded', 'succeeded']),
      'succeeded',
    );
  });

  test('success with pending steps is partial success', () {
    expect(
      JiraExecutionState.aggregate(['succeeded', 'pending']),
      'partiallySucceeded',
    );
  });

  test('rejected step stops execution', () {
    expect(JiraExecutionState.aggregate(['succeeded', 'rejected']), 'stopped');
  });

  test('notSent step stops execution', () {
    expect(JiraExecutionState.aggregate(['notSent', 'pending']), 'stopped');
  });

  test('unknown outcome takes precedence', () {
    expect(
      JiraExecutionState.aggregate([
        'succeeded',
        'sending',
        'unknown',
        'rejected',
      ]),
      'requiresReconciliation',
    );
  });

  test('unsupported states fail closed', () {
    expect(
      () => JiraExecutionState.aggregate(['unexpected']),
      throwsFormatException,
    );
  });
}
