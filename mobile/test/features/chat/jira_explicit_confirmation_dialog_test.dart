import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syntrace/features/chat/data/jira_write/jira_metadata_review.dart';
import 'package:syntrace/features/chat/presentation/jira_write/jira_explicit_confirmation_dialog.dart';

void main() {
  const phrase = 'DELETE SYNT-120';

  JiraMetadataReview review({DateTime? expires}) => JiraMetadataReview.fromJson(
    {
      'contractVersion': 1,
      'previewId': 'preview',
      'projectId': 'project',
      'revision': 1,
      'executionEnabled': false,
      'persisted': false,
      'state': 'readyForConfirmation',
      'confirmationAvailable': true,
      'requiresExplicitBulkOrDestructiveConfirmation': true,
      'explicitConfirmationText': phrase,
      'reviewedActions': [
        {'operation': 'delete', 'issueKey': 'SYNT-120'},
      ],
      'totalActionsIncludingSubtasks': 1,
      'deleteSubtasks': false,
      'creationCorrelationMarkerAdded': false,
      'reviewToken': 'test-token',
      'reviewExpiresAtUtc':
          (expires ?? DateTime.now().toUtc().add(const Duration(minutes: 4)))
              .toIso8601String(),
      'actions': [
        {
          'actionIndex': 0,
          'operation': 'delete',
          'issueKey': 'SYNT-120',
          'targetSummary': 'Test issue',
          'blockers': [],
        },
      ],
    },
    expectedPreviewId: 'preview',
    expectedProjectId: 'project',
    expectedRevision: 1,
    expectedActions: [
      {'operation': 'delete', 'issueKey': 'SYNT-120'},
    ],
  );

  Future<void> open(
    WidgetTester tester, {
    required JiraMetadataReview metadata,
    required bool Function() allowed,
    ValueChanged<String?>? onResult,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                final result = await showDialog<String>(
                  context: context,
                  builder: (_) => JiraExplicitConfirmationDialog(
                    review: metadata,
                    isAllowed: allowed,
                  ),
                );
                onResult?.call(result);
              },
              child: const Text('Open review'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open review'));
    await tester.pumpAndSettle();
  }

  FilledButton confirmButton(WidgetTester tester) =>
      tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, 'Save confirmation'),
      );

  testWidgets('confirmation text is not prefilled', (tester) async {
    await open(tester, metadata: review(), allowed: () => true);

    expect(confirmButton(tester).onPressed, isNull);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('incorrect confirmation text is rejected', (tester) async {
    await open(tester, metadata: review(), allowed: () => true);

    await tester.enterText(find.byType(TextField), 'DELETE SYNT-121');
    await tester.pump();

    expect(confirmButton(tester).onPressed, isNull);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('exact confirmation text enables confirmation', (tester) async {
    String? result;

    await open(
      tester,
      metadata: review(),
      allowed: () => true,
      onResult: (value) => result = value,
    );

    await tester.enterText(find.byType(TextField), phrase);
    await tester.pump();

    expect(confirmButton(tester).onPressed, isNotNull);

    await tester.tap(find.widgetWithText(FilledButton, 'Save confirmation'));

    await tester.pumpAndSettle();

    expect(result, phrase);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('permission revocation closes sensitive review', (tester) async {
    var allowed = true;

    await open(tester, metadata: review(), allowed: () => allowed);

    await tester.enterText(find.byType(TextField), phrase);
    await tester.pump();

    allowed = false;

    await tester.pump(const Duration(milliseconds: 600));
    await tester.pumpAndSettle();

    expect(find.text('SYNT-120'), findsNothing);
    expect(find.text('Save confirmation'), findsNothing);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('expired review does not expose confirmation', (tester) async {
    await open(
      tester,
      metadata: review(
        expires: DateTime.now().toUtc().subtract(const Duration(minutes: 1)),
      ),
      allowed: () => true,
    );

    expect(find.text('Save confirmation'), findsNothing);
    expect(find.byType(TextField), findsNothing);

    await tester.pumpWidget(const SizedBox.shrink());
  });
}
