import 'package:flutter_test/flutter_test.dart';
import 'package:syntrace/features/meetings/data/models/meeting_draft_review_request.dart';
import 'package:syntrace/features/meetings/data/models/meeting_draft_review_policy.dart';

void main() {
  test('approve without edits sends no editable fields', () {
    final request = MeetingDraftReviewRequest(
      expectedRevision: 0,
      action: MeetingDraftAction.approve,
    );

    expect(request.toJson(), {'expectedRevision': 0, 'action': 'approve'});
  });

  test('save without edits is invalid', () {
    expect(
      () => MeetingDraftReviewRequest(
        expectedRevision: 0,
        action: MeetingDraftAction.save,
      ),
      throwsFormatException,
    );
  });

  test('empty arrays intentionally clear lists', () {
    final request = MeetingDraftReviewRequest(
      expectedRevision: 2,
      action: MeetingDraftAction.save,
      acceptance: [],
      subtasks: [],
      description: '',
    );

    expect(request.toJson()['acceptance'], isEmpty);
    expect(request.toJson()['subtasks'], isEmpty);
    expect(request.toJson()['description'], '');
  });

  test('omitted fields are not serialized', () {
    final request = MeetingDraftReviewRequest(
      expectedRevision: 2,
      action: MeetingDraftAction.save,
      title: 'Updated title',
    );

    expect(request.toJson().containsKey('description'), isFalse);
    expect(request.toJson().containsKey('acceptance'), isFalse);
    expect(request.toJson().containsKey('subtasks'), isFalse);
  });

  test('rejects invalid revision', () {
    expect(
      () => MeetingDraftReviewRequest(
        expectedRevision: -1,
        action: MeetingDraftAction.approve,
      ),
      throwsFormatException,
    );
  });

  test('rejects blank task title', () {
    expect(
      () => MeetingDraftReviewRequest(
        expectedRevision: 0,
        action: MeetingDraftAction.save,
        title: '  ',
      ),
      throwsFormatException,
    );
  });

  test('rejects oversized description', () {
    expect(
      () => MeetingDraftReviewRequest(
        expectedRevision: 0,
        action: MeetingDraftAction.save,
        description: List.filled(4001, 'a').join(),
      ),
      throwsFormatException,
    );
  });

  test('subtask serializes only allowed editable fields', () {
    final task = MeetingDraftSubtask(title: 'Implement API', tag: 'Backend');

    expect(task.toJson(), {'title': 'Implement API', 'tag': 'Backend'});
  });

  const read = 'Meetings.ReadApproved';
  const edit = 'Meetings.Edit';
  const approve = 'Meetings.Approve';

  test('save requires approved read and edit', () {
    expect(MeetingDraftReviewPolicy.canSave({read, edit}.contains), isTrue);
    expect(MeetingDraftReviewPolicy.canSave({edit}.contains), isFalse);
    expect(MeetingDraftReviewPolicy.canSave({read}.contains), isFalse);
  });

  test('approval without edits does not require edit', () {
    expect(
      MeetingDraftReviewPolicy.canApprove({read, approve}.contains),
      isTrue,
    );
  });

  test('approval with edits requires edit permission', () {
    expect(
      MeetingDraftReviewPolicy.canApprove(
        {read, approve}.contains,
        hasEdits: true,
      ),
      isFalse,
    );

    expect(
      MeetingDraftReviewPolicy.canApprove(
        {read, approve, edit}.contains,
        hasEdits: true,
      ),
      isTrue,
    );
  });

  test('approval requires approved read permission', () {
    expect(MeetingDraftReviewPolicy.canApprove({approve}.contains), isFalse);
  });

  Map<String, dynamic> draft() => {
    'id': 'draft',
    'status': 'pending',
    'revision': 0,
    'stale': false,
    'jiraKey': null,
  };

  bool reviewable(Map<String, dynamic> value) =>
      MeetingDraftReviewPolicy.isReviewable(
        meeting: {'status': 'approved'},
        item: {'status': 'approved', 'needsReview': false},
        draft: value,
      );

  test('approved meeting pending draft is reviewable', () {
    expect(reviewable(draft()), isTrue);
  });

  test('stale drafts cannot be reviewed', () {
    expect(reviewable(draft()..['stale'] = true), isFalse);
  });

  test('published drafts cannot be reviewed', () {
    expect(reviewable(draft()..['jiraKey'] = 'SYNT-100'), isFalse);
  });

  test('already approved drafts cannot be reviewed again', () {
    expect(reviewable(draft()..['status'] = 'approved'), isFalse);
  });

  test('legacy missing revision defaults to zero', () {
    expect(MeetingDraftReviewPolicy.revisionOf(draft()..remove('revision')), 0);
  });

  test('malformed revision is rejected', () {
    expect(reviewable(draft()..['revision'] = '0'), isFalse);
  });

  test('item requiring review blocks draft review', () {
    expect(
      MeetingDraftReviewPolicy.isReviewable(
        meeting: {'status': 'approved'},
        item: {'status': 'approved', 'needsReview': true},
        draft: draft(),
      ),
      isFalse,
    );
  });

  Map<String, dynamic> response() => {
    'sourceId': 'meeting',
    'projectKey': 'SYNT',
    'status': 'approved',
    'items': [
      {
        'status': 'approved',
        'needsReview': false,
        'drafts': [
          draft()
            ..['revision'] = 1
            ..['status'] = 'approved',
        ],
      },
    ],
  };

  void validate(Map<String, dynamic> value) =>
      MeetingDraftReviewPolicy.validateResponse(
        value,
        meetingId: 'meeting',
        projectKey: 'SYNT',
        draftId: 'draft',
        request: MeetingDraftReviewRequest(
          expectedRevision: 0,
          action: MeetingDraftAction.approve,
        ),
      );

  test('validates approved draft with incremented revision', () {
    expect(() => validate(response()), returnsNormally);
  });

  test('rejects incorrect meeting identity', () {
    expect(
      () => validate(response()..['sourceId'] = 'other'),
      throwsFormatException,
    );
  });

  test('rejects incorrect project scope', () {
    expect(
      () => validate(response()..['projectKey'] = 'OTHER'),
      throwsFormatException,
    );
  });

  test('rejects missing updated draft', () {
    expect(() => validate(response()..['items'] = []), throwsFormatException);
  });

  test('rejects unchanged draft revision', () {
    final data = response();
    data['items'][0]['drafts'][0]['revision'] = 0;

    expect(() => validate(data), throwsFormatException);
  });

  test('approval response must not represent Jira publication', () {
    final data = response();
    data['items'][0]['drafts'][0]['jiraKey'] = 'SYNT-100';

    expect(() => validate(data), throwsFormatException);
  });
}
