import 'package:flutter_test/flutter_test.dart';
import 'package:syntrace/features/traceability/data/requirement_matrix_model.dart';

void main() {
  Map<String, dynamic> row({
    String state = 'partial',
    bool activity = true,
    String delivery = 'notEvaluated',
  }) => {
    'requirementId': 'r',
    'evidenceId': 'e',
    'sourceId': 's',
    'sourceVersion': 2,
    'sourceKind': 'Requirements',
    'sourceTitle': 'Source',
    'requirement': 'Requirement',
    'approvedAtUtc': null,
    'jira': {
      'state': state,
      'linkedWorkItems': 0,
      'linkedDefects': null,
      'needsReviewLinks': 2,
    },
    'github': {
      'state': state,
      'canReadActivity': activity,
      'canReadCode': false,
      'confirmedCommits': 0,
      'confirmedPullRequests': null,
      'confirmedFiles': 5,
      'needsReviewLinks': 1,
    },
    'testing': {
      'currentCases': 0,
      'priorRevisionCases': 1,
      'executedCases': 0,
      'reportedPassed': 0,
      'reportedFailed': 0,
      'blocked': 0,
      'notExecuted': 0,
      'unknownOutcome': 0,
      'executionCoveragePercent': null,
      'reportedPassCoveragePercent': null,
      'state': 'needsReview',
      'evidenceType': 'manualReported',
    },
    'deliveryEvaluationState': delivery,
    'latestRecordedDecision': {
      'decisionId': 'd',
      'decision': 'accepted',
      'evidenceId': 'old',
      'sourceVersion': 1,
      'reviewedAtUtc': '2026-12-07T00:00:00Z',
      'matchesCurrentRequirementRevision': false,
    },
  };
  test('preserves nullable counts, partial state and prior evidence', () {
    final r = RequirementMatrixRow.fromJson(row());
    expect(r.jira.state, 'partial');
    expect(r.jira.linkedWorkItems, 0);
    expect(r.jira.linkedDefects, isNull);
    expect(r.jira.needsReviewLinks, 2);
    expect(r.github.confirmedCommits, 0);
    expect(r.github.confirmedFiles, isNull);
    expect(r.testing.executionCoveragePercent, isNull);
    expect(r.testing.priorRevisionCases, 1);
    expect(r.deliveryEvaluationState, 'notEvaluated');
    expect(r.latestRecordedDecision!.decision, 'accepted');
    expect(
      r.latestRecordedDecision!.matchesCurrentRequirementRevision,
      isFalse,
    );
  });
  test('restricted dimensions suppress counts and recorded decision', () {
    final r = RequirementMatrixRow.fromJson(
      row(state: 'restricted', activity: false, delivery: 'restricted'),
    );
    expect(r.jira.linkedWorkItems, isNull);
    expect(r.jira.needsReviewLinks, isNull);
    expect(r.github.confirmedCommits, isNull);
    expect(r.github.needsReviewLinks, isNull);
    expect(r.latestRecordedDecision, isNull);
  });
  test('page preserves server offset and next offset', () {
    final json = <String, dynamic>{
      'projectId': 'p',
      'items': [row()],
      'offset': 0,
      'limit': 30,
      'total': 31,
      'nextOffset': 30,
      'calculatedAtUtc': '2026-12-07T00:00:00Z',
    };
    final page = RequirementMatrixPage.fromJson(json);
    expect(page.nextOffset, 30);
    expect(page.items.single.requirementId, 'r');
    expect(
      () => RequirementMatrixPage.fromJson({...json, 'nextOffset': 0}),
      throwsFormatException,
    );
  });
}
