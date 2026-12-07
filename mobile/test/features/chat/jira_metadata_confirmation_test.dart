import 'package:flutter_test/flutter_test.dart';
import 'package:syntrace/features/chat/data/jira_write/jira_confirmed_preview.dart';
import 'package:syntrace/features/chat/data/jira_write/jira_metadata_request.dart';
import 'package:syntrace/features/chat/data/jira_write/jira_metadata_review.dart';

void main() {
  Map<String, dynamic> receipt() => {
    'contractVersion': 1,
    'status': 'confirmed',
    'previewId': 'p',
    'projectId': 'project',
    'reviewedRevision': 20,
    'revision': 21,
    'confirmedAtUtc': '2026-12-07T10:00:00Z',
    'expiresAtUtc': '2026-12-07T10:30:00Z',
    'persisted': true,
    'executionEnabled': false,
    'executed': false,
    'executionState': 'notStarted',
  };
  JiraConfirmedPreview parse(Map<String, dynamic> data) =>
      JiraConfirmedPreview.fromJson(
        data,
        expectedPreviewId: 'p',
        expectedProjectId: 'project',
        expectedRevision: 20,
      );
  test(
    'confirmation can advance final draft revision to 21',
    () => expect(parse(receipt()).revision, 21),
  );
  test(
    'rejects executed receipt',
    () => expect(
      () => parse(receipt()..['executed'] = true),
      throwsFormatException,
    ),
  );
  test(
    'rejects wrong reviewed revision',
    () => expect(
      () => parse(receipt()..['reviewedRevision'] = 19),
      throwsFormatException,
    ),
  );
  test(
    'rejects wrong project',
    () => expect(
      () => parse(receipt()..['projectId'] = 'other'),
      throwsFormatException,
    ),
  );
  test('confirmation serializes reviewed choices only', () {
    final request = JiraConfirmationRequest(
      metadata: JiraMetadataRequest(
        expectedRevision: 1,
        choices: [
          JiraMetadataChoice(actionIndex: 0, assigneeAccountId: 'account'),
        ],
      ),
      reviewToken: 'server-token',
      confirmed: true,
    );
    expect(request.toJson(), {
      'expectedRevision': 1,
      'choices': [
        {'actionIndex': 0, 'assigneeAccountId': 'account'},
      ],
      'reviewToken': 'server-token',
      'confirmed': true,
    });
  });
  test(
    'rejects duplicate action choices',
    () => expect(
      () => JiraMetadataRequest(
        expectedRevision: 1,
        choices: [
          JiraMetadataChoice(actionIndex: 0),
          JiraMetadataChoice(actionIndex: 0),
        ],
      ),
      throwsFormatException,
    ),
  );
  test(
    'explicit confirmation required',
    () => expect(
      () => JiraConfirmationRequest(
        metadata: JiraMetadataRequest(expectedRevision: 1, choices: []),
        reviewToken: 'token',
        confirmed: false,
      ),
      throwsFormatException,
    ),
  );
  Map<String, dynamic> review() => {
    'contractVersion': 1,
    'previewId': 'p',
    'projectId': 'project',
    'revision': 1,
    'executionEnabled': false,
    'persisted': false,
    'state': 'readyForConfirmation',
    'confirmationAvailable': true,
    'explicitConfirmationText': null,
    'reviewedActions': [
      {'operation': 'create'},
    ],
    'totalActionsIncludingSubtasks': 1,
    'deleteSubtasks': false,
    'requiresExplicitBulkOrDestructiveConfirmation': false,
    'reviewToken': 'token',
    'reviewExpiresAtUtc': '2026-12-07T10:05:00Z',
    'actions': [
      {'actionIndex': 0, 'operation': 'create', 'blockers': []},
    ],
  };
  JiraMetadataReview parseReview(Map<String, dynamic> data) =>
      JiraMetadataReview.fromJson(
        data,
        expectedPreviewId: 'p',
        expectedProjectId: 'project',
        expectedRevision: 1,
        expectedActions: [
          {'operation': 'create'},
        ],
      );
  test('review token expires at server timestamp', () {
    final r = parseReview(review());
    expect(r.canConfirmAt(DateTime.utc(2026, 12, 7, 10)), isTrue);
    expect(r.canConfirmAt(DateTime.utc(2026, 12, 7, 10, 5)), isFalse);
  });
  test(
    'rejects confirmation with metadata blockers',
    () => expect(
      () => parseReview(
        review()
          ..['actions'] = [
            {
              'actionIndex': 0,
              'operation': 'create',
              'blockers': [
                {'code': 'missingRequiredField'},
              ],
            },
          ],
      ),
      throwsFormatException,
    ),
  );
  test(
    'rejects changed operation scope',
    () => expect(
      () => parseReview(
        review()
          ..['actions'] = [
            {'actionIndex': 0, 'operation': 'delete', 'blockers': []},
          ],
      ),
      throwsFormatException,
    ),
  );
}
