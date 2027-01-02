import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syntrace/features/chat/data/jira_write/jira_metadata_review.dart';
import 'package:syntrace/features/chat/presentation/jira_write/jira_creation_correlation_notice.dart';
import 'package:syntrace/features/chat/presentation/jira_write/jira_metadata_blocker_message.dart';

void main() {
  Map<String, dynamic> payload() => {
    'contractVersion': 1,
    'previewId': 'preview',
    'projectId': 'project',
    'revision': 1,
    'executionEnabled': false,
    'persisted': false,
    'state': 'readyForConfirmation',
    'confirmationAvailable': true,
    'requiresExplicitBulkOrDestructiveConfirmation': false,
    'explicitConfirmationText': null,
    'reviewedActions': [
      {'operation': 'create'},
    ],
    'totalActionsIncludingSubtasks': 1,
    'deleteSubtasks': false,
    'creationCorrelationMarkerAdded': true,
    'reviewToken': 'server-token',
    'reviewExpiresAtUtc': '2026-12-07T10:05:00Z',
    'actions': [
      {'actionIndex': 0, 'operation': 'create', 'blockers': []},
    ],
  };

  JiraMetadataReview parse(Map<String, dynamic> json) =>
      JiraMetadataReview.fromJson(
        json,
        expectedPreviewId: 'preview',
        expectedProjectId: 'project',
        expectedRevision: 1,
        expectedActions: [
          {'operation': 'create'},
        ],
      );

  test('reads the server correlation marker', () {
    expect(parse(payload()).creationCorrelationMarkerAdded, isTrue);
  });

  test('supports an older metadata contract', () {
    final data = payload()..remove('creationCorrelationMarkerAdded');

    expect(parse(data).creationCorrelationMarkerAdded, isFalse);
  });

  test('rejects non-boolean correlation marker', () {
    expect(
      () => parse(payload()..['creationCorrelationMarkerAdded'] = 'true'),
      throwsFormatException,
    );
  });

  test('rejects inconsistent creation marker', () {
    expect(
      () => parse(payload()..['creationCorrelationMarkerAdded'] = false),
      throwsFormatException,
    );
  });

  test('labels blocker disables confirmation', () {
    final data = payload()
      ..['confirmationAvailable'] = false
      ..['state'] = 'needsInput'
      ..['reviewToken'] = null
      ..['reviewExpiresAtUtc'] = null
      ..['actions'] = [
        {
          'actionIndex': 0,
          'operation': 'create',
          'blockers': [
            {'code': 'createFieldNotSettable', 'field': 'labels'},
          ],
        },
      ];

    final review = parse(data);

    expect(review.canConfirmAt(DateTime.utc(2026, 12, 7, 10)), isFalse);

    expect(review.creationCorrelationMarkerAdded, isTrue);
  });

  test('explains correlation label blocker', () {
    expect(
      jiraMetadataBlockerMessage({
        'code': 'createFieldNotSettable',
        'field': 'labels',
      }),
      contains('system correlation label'),
    );
  });

  test('unknown blocker remains visible', () {
    expect(
      jiraMetadataBlockerMessage({'code': 'futureServerBlocker'}),
      'futureServerBlocker',
    );
  });

  testWidgets('explains creation protection during review', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: JiraCreationCorrelationNotice())),
    );

    expect(find.text('Duplicate creation protection'), findsOneWidget);

    expect(find.textContaining('system correlation label'), findsOneWidget);

    expect(
      find.text('No Jira changes are made during this review.'),
      findsOneWidget,
    );
  });
}
