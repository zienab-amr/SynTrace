import 'package:flutter_test/flutter_test.dart';
import 'package:syntrace/features/chat/data/jira_write/jira_execution_ledger.dart';

void main() {
  Map<String, dynamic> payload({
    bool staged = true,
    bool executionEnabled = false,
  }) => {
    'contractVersion': 1,
    'previewId': 'preview-1',
    'projectId': 'project-1',
    'projectKey': 'SYNT',
    'revision': 3,
    'state': staged ? 'staged' : 'notStaged',
    'persisted': staged,
    'executionEnabled': executionEnabled,
    'executed': false,
    'executionState': 'notStarted',
    'planFingerprint': staged ? 'server-fingerprint' : null,
    'steps': [
      if (staged)
        {
          'stepIndex': 0,
          'actionIndex': 0,
          'operation': 'create',
          'issueKey': null,
          'parentStepIndex': null,
          'state': 'pending',
          'createdAtUtc': '2026-12-07T20:00:00Z',
          'attemptStartedAtUtc': null,
          'completedAtUtc': null,
          'resultIssueKey': null,
          'httpStatus': null,
        },
    ],
  };

  JiraExecutionLedger parse(Map<String, dynamic> data) =>
      JiraExecutionLedger.fromJson(
        data,
        expectedPreviewId: 'preview-1',
        expectedProjectId: 'project-1',
        expectedRevision: 3,
      );

  test('parses persisted staged ledger', () {
    final ledger = parse(payload());
    expect(ledger.isStaged, isTrue);
    expect(ledger.steps.length, 1);
    expect(ledger.steps.first.state, 'pending');
    expect(ledger.executed, isFalse);
  });

  test('parses notStaged ledger', () {
    final ledger = parse(payload(staged: false));
    expect(ledger.isStaged, isFalse);
    expect(ledger.steps, isEmpty);
    expect(ledger.planFingerprint, isNull);
  });

  test('accepts the server-enabled Staging gate', () {
    final ledger = parse(payload(executionEnabled: true));
    expect(ledger.executionEnabled, isTrue);
    expect(ledger.executed, isFalse);
  });

  test('rejects executed ledger', () {
    expect(() => parse(payload()..['executed'] = true), throwsFormatException);
  });

  test('rejects another preview identity', () {
    expect(
      () => parse(payload()..['previewId'] = 'other'),
      throwsFormatException,
    );
  });

  test('rejects another confirmed revision', () {
    expect(() => parse(payload()..['revision'] = 4), throwsFormatException);
  });

  test('rejects staged state without persistence', () {
    expect(
      () => parse(payload()..['persisted'] = false),
      throwsFormatException,
    );
  });

  test('rejects staged state without fingerprint', () {
    expect(
      () => parse(payload()..['planFingerprint'] = null),
      throwsFormatException,
    );
  });

  test('rejects unexpected step completion', () {
    final data = payload();
    (data['steps'] as List).first['completedAtUtc'] = '2026-12-07T20:01:00Z';

    expect(() => parse(data), throwsFormatException);
  });

  test('rejects invalid step ordering', () {
    final data = payload();
    (data['steps'] as List).first['stepIndex'] = 1;

    expect(() => parse(data), throwsFormatException);
  });
}
