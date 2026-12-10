class MeetingDraftSubtask {
  MeetingDraftSubtask({required String title, String? tag, String? assignee})
    : title = validateShort(title),
      tag = tag == null ? null : validateShort(tag),
      assignee = assignee == null ? null : validateShort(assignee);

  final String title;
  final String? tag;
  final String? assignee;

  static String validateShort(String value) {
    final text = value.trim();

    if (text.isEmpty || text.length > 255) {
      throw const FormatException(
        'Text must contain between 1 and 255 characters.',
      );
    }

    return text;
  }

  Map<String, dynamic> toJson() => {
    'title': title,
    if (tag != null) 'tag': tag,
    if (assignee != null) 'assignee': assignee,
  };
}

enum MeetingDraftAction { save, approve }

class MeetingDraftReviewRequest {
  MeetingDraftReviewRequest({
    required this.expectedRevision,
    required this.action,
    String? title,
    this.description,
    List<String>? acceptance,
    List<MeetingDraftSubtask>? subtasks,
  }) : title = title == null ? null : MeetingDraftSubtask.validateShort(title),
       acceptance = acceptance == null
           ? null
           : List.unmodifiable(
               acceptance.map(MeetingDraftSubtask.validateShort),
             ),
       subtasks = subtasks == null ? null : List.unmodifiable(subtasks) {
    if (expectedRevision < 0 || expectedRevision >= 2147483647) {
      throw const FormatException('Invalid draft revision.');
    }

    if ((description?.length ?? 0) > 4000 ||
        (this.acceptance?.length ?? 0) > 50 ||
        (this.subtasks?.length ?? 0) > 50) {
      throw const FormatException('Draft content exceeds supported limits.');
    }

    if (action == MeetingDraftAction.save && !hasEdits) {
      throw const FormatException('Save requires at least one edited field.');
    }
  }

  final int expectedRevision;
  final MeetingDraftAction action;
  final String? title;
  final String? description;
  final List<String>? acceptance;
  final List<MeetingDraftSubtask>? subtasks;

  bool get hasEdits =>
      title != null ||
      description != null ||
      acceptance != null ||
      subtasks != null;

  Map<String, dynamic> toJson() => {
    'expectedRevision': expectedRevision,
    'action': action.name,
    if (title != null) 'title': title,
    if (description != null) 'description': description,
    if (acceptance != null) 'acceptance': acceptance,
    if (subtasks != null)
      'subtasks': subtasks!.map((task) => task.toJson()).toList(),
  };
}
