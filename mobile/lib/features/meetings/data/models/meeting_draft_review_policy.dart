import 'meeting_draft_review_request.dart';

class MeetingDraftReviewPolicy {
  MeetingDraftReviewPolicy._();

  static bool canSave(bool Function(String) allows) =>
      allows('Meetings.ReadApproved') && allows('Meetings.Edit');

  static bool canApprove(
    bool Function(String) allows, {
    bool hasEdits = false,
  }) =>
      allows('Meetings.ReadApproved') &&
      allows('Meetings.Approve') &&
      (!hasEdits || allows('Meetings.Edit'));

  static bool allowsRequest(
    MeetingDraftReviewRequest request,
    bool Function(String) allows,
  ) => switch (request.action) {
    MeetingDraftAction.save => canSave(allows),
    MeetingDraftAction.approve => canApprove(
      allows,
      hasEdits: request.hasEdits,
    ),
  };

  static int? revisionOf(Map<String, dynamic> draft) {
    if (!draft.containsKey('revision')) return 0;

    final revision = draft['revision'];

    if (revision is! int || revision < 0 || revision >= 2147483647) {
      return null;
    }

    return revision;
  }

  static bool isReviewable({
    required Map<String, dynamic> meeting,
    required Map<String, dynamic> item,
    required Map<String, dynamic> draft,
  }) {
    final id = draft['id'];
    final jiraKey = draft['jiraKey'];

    return meeting['status'] == 'approved' &&
        item['status'] == 'approved' &&
        item['needsReview'] == false &&
        draft['status'] == 'pending' &&
        draft['stale'] == false &&
        id is String &&
        id.trim().isNotEmpty &&
        (jiraKey == null || (jiraKey is String && jiraKey.trim().isEmpty)) &&
        revisionOf(draft) != null;
  }

  static void validateResponse(
    Map<String, dynamic> response, {
    required String meetingId,
    required String projectKey,
    required String draftId,
    required MeetingDraftReviewRequest request,
  }) {
    if (response['sourceId'] != meetingId ||
        response['projectKey'] != projectKey ||
        response['status'] != 'approved' ||
        response['items'] is! List) {
      throw const FormatException('Unexpected meeting review response scope.');
    }

    var matches = 0;

    for (final rawItem in response['items'] as List) {
      if (rawItem is! Map || rawItem['drafts'] is! List) {
        throw const FormatException('Invalid meeting draft data.');
      }

      for (final rawDraft in rawItem['drafts'] as List) {
        if (rawDraft is! Map) {
          throw const FormatException('Invalid meeting draft.');
        }

        if (rawDraft['id'] != draftId) continue;

        matches++;

        final expectedStatus = request.action == MeetingDraftAction.approve
            ? 'approved'
            : 'pending';

        final key = rawDraft['jiraKey'];

        if (rawItem['status'] != 'approved' ||
            rawItem['needsReview'] != false ||
            rawDraft['status'] != expectedStatus ||
            rawDraft['stale'] != false ||
            rawDraft['revision'] != request.expectedRevision + 1 ||
            (key != null && (key is! String || key.trim().isNotEmpty))) {
          throw const FormatException('Unexpected updated draft state.');
        }
      }
    }

    if (matches != 1) {
      throw const FormatException(
        'Updated draft identity could not be verified.',
      );
    }
  }
}
