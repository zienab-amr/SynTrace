import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syntrace/features/meetings/data/models/meeting_publication_models.dart';
import 'package:syntrace/features/meetings/data/repositories/meeting_publication_repository.dart';
import 'package:syntrace/features/meetings/data/repositories/meeting_web_trial.dart';
import 'package:syntrace/features/meetings/presentation/widgets/details/meeting_publication_ledger_card.dart';

void main() {
  const requestId = 'a1111111-1111-4111-8111-111111111111';
  const publicationId = 'b2222222-2222-4222-8222-222222222222';
  final fingerprint = List.filled(64, 'A').join();
  MeetingPublicationRequest request({
    List<MeetingPublicationChoice> choices = const [],
  }) => MeetingPublicationRequest(
    expectedRevision: 3,
    requestId: requestId,
    parentIssueTypeId: '10001',
    subtaskIssueTypeId: '10004',
    choices: choices,
  );
  final selected = [
    MeetingPublicationChoice(ordinal: 0, accountId: 'account-1'),
    MeetingPublicationChoice(ordinal: 1, accountId: 'account-2'),
  ];
  Map<String, dynamic> preparation({bool ready = true}) => {
    'contractVersion': 1,
    'meetingId': 'meeting',
    'draftId': 'draft',
    'expectedRevision': 3,
    'requestId': requestId,
    'projectKey': 'JIRA',
    'title': 'Parent',
    'description': 'Description',
    'acceptance': ['Works'],
    'subtasks': [
      for (var i = 0; i < 2; i++)
        {
          'ordinal': i,
          'title': 'Same title',
          'tag': 'Backend',
          'assignee': 'Same name',
        },
    ],
    'parentIssueTypeId': '10001',
    'subtaskIssueTypeId': '10004',
    'parentIssueTypes': [
      {'id': '10001', 'name': 'Task'},
    ],
    'subtaskIssueTypes': [
      {'id': '10004', 'name': 'Subtask'},
    ],
    'subtaskAssignees': [
      for (var i = 0; i < 2; i++)
        {
          'ordinal': i,
          'suggestedName': 'Same name',
          'selectedAccountId': ready ? 'account-${i + 1}' : null,
          'options': [
            {'accountId': 'account-${i + 1}', 'displayName': 'Same name'},
          ],
          'nextStartAt': ready ? null : 50,
          'searchLimited': !ready,
        },
    ],
    'blockers': ready
        ? []
        : [
            {
              'code': 'subtaskAssigneeResolutionRequired',
              'field': 'assignee',
              'detail': 'ordinal:0',
            },
          ],
    'payloadFingerprint': ready ? fingerprint : null,
    'readyForStaging': ready,
    'publicationEnabled': false,
    'published': false,
  };
  MeetingPublicationPreparation parsePrep(
    Map<String, dynamic> data,
    MeetingPublicationRequest input,
  ) => MeetingPublicationPreparation.fromJson(
    data,
    meetingId: 'meeting',
    draftId: 'draft',
    request: input,
  );

  test('same operator and revision have stable request identity', () {
    String id(int revision) => meetingPublicationRequestId(
      tenantId: 'tenant',
      userId: 'user',
      meetingId: 'meeting',
      draftId: 'draft',
      revision: revision,
    );
    expect(id(3), id(3));
    expect(id(3), isNot(id(4)));
    expect(publicationUuid(id(3)), id(3));
  });
  test('rejects duplicate assignee ordinals', () {
    expect(
      () => request(choices: [selected.first, selected.first]),
      throwsFormatException,
    );
  });
  test('rejects mixed search and explicit selection', () {
    expect(
      () => MeetingPublicationChoice(
        ordinal: 0,
        accountId: 'account-1',
        search: 'Name',
      ),
      throwsFormatException,
    );
  });
  test('rejects invalid assignee pagination', () {
    expect(
      () => MeetingPublicationChoice(ordinal: 0, search: 'Name', startAt: 1),
      throwsFormatException,
    );
  });
  test('one matching display name does not select an account', () {
    final value = parsePrep(preparation(ready: false), request());
    expect(value.ready, isFalse);
    expect(value.assignees.first.selectedAccountId, isNull);
    expect(value.stageRequest, throwsStateError);
  });
  test(
    'duplicate titles retain ordinal-specific selections through staging',
    () {
      final value = parsePrep(preparation(), request(choices: selected));
      expect(value.subtasks.map((s) => s.ordinal), [0, 1]);
      expect(value.subtasks[0].title, value.subtasks[1].title);
      final body = value.stageRequest().toJson();
      expect(body['requestId'], requestId);
      expect(body['payloadFingerprint'], fingerprint);
      expect(body['assigneeChoices'], [
        {'ordinal': 0, 'accountId': 'account-1', 'startAt': 0},
        {'ordinal': 1, 'accountId': 'account-2', 'startAt': 0},
      ]);
      expect(value.publicationEnabled, isFalse);
    },
  );
  test('server cannot substitute an unselected account', () {
    expect(() => parsePrep(preparation(), request()), throwsFormatException);
  });
  test('rejects invalid preparation fingerprint', () {
    expect(
      () => parsePrep(
        preparation()..['payloadFingerprint'] = 'bad',
        request(choices: selected),
      ),
      throwsFormatException,
    );
  });
  test('rejects preparation from another request', () {
    expect(
      () => parsePrep(
        preparation()..['requestId'] = publicationId,
        request(choices: selected),
      ),
      throwsFormatException,
    );
  });
  test('publication requires both grants and release gate stays closed', () {
    expect(
      MeetingPublicationRepository.canAccess(
        {'Meetings.ReadApproved'}.contains,
      ),
      isFalse,
    );
    expect(
      MeetingPublicationRepository.canAccess(
        {'Meetings.PublishJiraTasks'}.contains,
      ),
      isFalse,
    );
    expect(
      MeetingPublicationRepository.canAccess(
        {'Meetings.ReadApproved', 'Meetings.PublishJiraTasks'}.contains,
      ),
      isTrue,
    );
    expect(MeetingPublicationRepository.executionReleaseApproved, isFalse);
  });

  Map<String, dynamic> status(List<String> states, {bool synced = false}) => {
    'contractVersion': 1,
    'meetingId': 'meeting',
    'draftId': 'draft',
    'publicationId': publicationId,
    'approvedRevision': 3,
    'requestId': requestId,
    'payloadFingerprint': fingerprint,
    'state': MeetingPublicationStatus.aggregate(states, synced),
    'publicationEnabled': false,
    'published': states.every((s) => s == 'succeeded'),
    'aiCompletionSynced': synced,
    'jiraKey': states.first == 'succeeded' ? 'JIRA-1' : null,
    'subtaskKeys': [
      for (var i = 1; i < states.length; i++)
        if (states[i] == 'succeeded') 'JIRA-${i + 1}',
    ],
    'steps': [
      for (var i = 0; i < states.length; i++)
        {
          'stepIndex': i,
          'parentStepIndex': i == 0 ? null : 0,
          'operation': i == 0 ? 'create' : 'createSubtask',
          'state': states[i],
          'resultIssueKey': states[i] == 'succeeded' ? 'JIRA-${i + 1}' : null,
          'httpStatus': states[i] == 'succeeded' ? 201 : null,
          'attemptStartedAtUtc': states[i] == 'pending'
              ? null
              : '2026-12-08T10:00:00Z',
          'completedAtUtc': states[i] == 'succeeded'
              ? '2026-12-08T10:01:00Z'
              : null,
          'recoveryEligible': states[i] == 'claimed' || states[i] == 'sending',
        },
    ],
  };
  MeetingPublicationStatus parseStatus(Map<String, dynamic> data) =>
      MeetingPublicationStatus.fromJson(
        data,
        meetingId: 'meeting',
        draftId: 'draft',
      );
  test('web trial restricts staging to one scoped SYNTECH task', () {
    final trial = MeetingWebTrial(requestId);
    final data = preparation()
      ..['projectKey'] = 'SYNTECH'
      ..['publicationEnabled'] = true
      ..['subtasks'] = []
      ..['subtaskAssignees'] = [];
    final plan = parsePrep(data, request());
    expect(trial.permits(plan, requestId), isTrue);
    expect(MeetingWebTrial('').permits(plan, requestId), isFalse);
    expect(trial.permits(plan, publicationId), isFalse);
    expect(MeetingWebTrial(publicationId).permits(plan, publicationId), isFalse);
    for (final change in [
      {'projectKey': 'OTHER'},
      {'publicationEnabled': false},
      {'parentIssueTypeId': '500'},
      {'subtasks': preparation()['subtasks']},
    ]) {
      final other = parsePrep({...data, ...change}, request());
      expect(trial.permits(other, requestId), isFalse);
    }
  });

  test('web trial requires the exact staged plan and consumes the attempt', () {
    final trial = MeetingWebTrial(requestId);
    final plan = parsePrep(
      preparation()
        ..['projectKey'] = 'SYNTECH'
        ..['publicationEnabled'] = true
        ..['subtasks'] = []
        ..['subtaskAssignees'] = [],
      request(),
    );
    final data = status(['pending'])..['publicationEnabled'] = true;
    final staged = parseStatus(data);
    final other = parseStatus({...data, 'payloadFingerprint': 'B' * 64});
    expect(trial.canSend(staged, requestId), isFalse);
    expect(() => trial.remember(plan, requestId, other), throwsStateError);
    trial.remember(plan, requestId, staged);
    expect(trial.canSend(staged, requestId), isTrue);
    expect(trial.canSend(staged, publicationId), isFalse);
    expect(trial.canSend(other, requestId), isFalse);
    trial.consume();
    expect(trial.canSend(staged, requestId), isFalse);
    expect(() => trial.remember(plan, requestId, staged), throwsStateError);
  });

  test('published parents retain ledger access without enabling preparation', () {
    expect(canInspectPublication({'status': 'published', 'jiraKey': 'SYNT-1'}), isTrue);
    expect(canInspectPublication({'status': 'approved'}), isTrue);
    expect(canInspectPublication({'status': 'pending'}), isFalse);
    expect(canInspectPublication({}), isFalse);
  });

  test('only one sequential enabled Jira step can be sent', () {
    MeetingPublicationStatus plan(List<String> states) =>
        parseStatus({...status(states), 'publicationEnabled': true});

    expect(parseStatus(status(['pending'])).canExecute(0), isFalse);
    final staged = plan(['pending', 'pending']);
    expect(staged.canExecute(-1), isFalse);
    expect(staged.canExecute(0), isTrue);
    expect(staged.canExecute(1), isFalse);
    expect(staged.canExecute(2), isFalse);
    final partial = plan(['succeeded', 'pending']);
    expect(partial.canExecute(0), isFalse);
    expect(partial.canExecute(1), isTrue);
    for (final value in ['claimed', 'sending', 'unknown', 'notSent', 'rejected', 'succeeded']) {
      expect(plan([value]).canExecute(0), isFalse);
      expect(plan(['pending', value]).canExecute(0), isFalse);
    }
  });
  test('server recovery flags allow readback or rearm without execution', () {
    for (final state in ['unknown', 'notSent']) {
      final data = status([state]);
      data['steps'][0]['recoveryEligible'] = true;
      final ledger = parseStatus(data);
      expect(ledger.canRecover(0), state == 'unknown');
      expect(ledger.canRecover(0, rearm: true), state == 'notSent');
      expect(ledger.canExecute(0), isFalse);
    }
  });
  test('staged is not published', () {
    final value = parseStatus(status(['pending', 'pending']));
    expect(value.published, isFalse);
    expect(value.state, 'staged');
  });
  test('partial takes precedence over definitely unsent child', () {
    final value = parseStatus(status(['succeeded', 'notSent']));
    expect(value.state, 'partial');
    expect(value.canRecover(1, rearm: true), isTrue);
    expect(value.canRecover(0, rearm: true), isFalse);
  });
  test('unknown blocks creation and is not definite failure', () {
    final value = parseStatus(status(['succeeded', 'unknown', 'pending']));
    expect(value.state, 'outcomeUnknown');
    expect(value.canRecover(1), isTrue);
    expect(value.canRecover(1, rearm: true), isFalse);
    expect(publicationRecoveryMessage('notObserved'), contains('uncertain'));
  });
  test('grace-period eligibility is server supplied', () {
    final data = status(['sending']);
    (data['steps'] as List).first['recoveryEligible'] = false;
    expect(parseStatus(data).canRecover(0), isFalse);
    expect(parseStatus(status(['sending'])).canRecover(0), isTrue);
  });
  test('all issues created but AI completion pending', () {
    final value = parseStatus(status(['succeeded', 'succeeded']));
    expect(value.published, isTrue);
    expect(value.synced, isFalse);
    expect(value.completionPending, isTrue);
    expect(value.state, 'completionPending');
    expect(value.canRecover(0), isFalse);
  });
  test('synchronized ledger is completed', () {
    final value = parseStatus(status(['succeeded'], synced: true));
    expect(value.state, 'completed');
    expect(value.completionPending, isFalse);
  });
  test('rejects false published flag and inconsistent result keys', () {
    expect(
      () => parseStatus(status(['pending'])..['published'] = true),
      throwsFormatException,
    );
    expect(
      () => parseStatus(status(['succeeded'])..['jiraKey'] = 'OTHER-1'),
      throwsFormatException,
    );
  });
  test('identity for recovery and completion is exact', () {
    final value = parseStatus(status(['succeeded']));
    expect(value.identityJson(), {
      'expectedRevision': 3,
      'requestId': requestId,
      'payloadFingerprint': fingerprint,
    });
    expect(
      value.samePlan(
        parseStatus(status(['succeeded'])..['requestId'] = publicationId),
      ),
      isFalse,
    );
  });
  testWidgets('completion is separate from external execution', (tester) async {
    var completed = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: MeetingPublicationLedgerCard(
              ledger: parseStatus(status(['succeeded'])),
              busy: false,
              onRecover: (_, _) {},
              onComplete: () => completed = true,
            ),
          ),
        ),
      ),
    );
    expect(find.text('Synchronize completion'), findsOneWidget);
    expect(find.text('Execute'), findsNothing);
    await tester.ensureVisible(find.text('Synchronize completion'));
    await tester.tap(find.text('Synchronize completion'));
    expect(completed, isTrue);
  });
  testWidgets('uncertain attempt offers review but not rearm', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: MeetingPublicationLedgerCard(
              ledger: parseStatus(status(['unknown'])),
              busy: false,
              onRecover: (_, _) {},
              onComplete: () {},
            ),
          ),
        ),
      ),
    );
    expect(find.text('Review recovery'), findsOneWidget);
    expect(find.text('Rearm unsent step'), findsNothing);
    expect(find.text('Synchronize completion'), findsNothing);
  });
}
