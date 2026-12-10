class JiraMetadataChoice {
  JiraMetadataChoice({
    required this.actionIndex,
    this.issueTypeId,
    this.subtaskTypeId,
    this.assigneeAccountId,
    this.transitionId,
    this.assigneeSearch,
    this.assigneeStartAt = 0,
  }) {
    if (actionIndex < 0 ||
        actionIndex >= 20 ||
        assigneeStartAt < 0 ||
        assigneeStartAt > 999) {
      throw const FormatException('Invalid Jira metadata choice.');
    }

    void validate(String? value, int max) {
      if (value != null &&
          (value.trim().isEmpty ||
              value.length > max ||
              RegExp(r'[\x00-\x1F\x7F]').hasMatch(value))) {
        throw const FormatException('Invalid Jira metadata reference.');
      }
    }

    validate(issueTypeId, 64);
    validate(subtaskTypeId, 64);
    validate(transitionId, 64);
    validate(assigneeAccountId, 255);
    validate(assigneeSearch, 255);
  }

  final int actionIndex;
  final String? issueTypeId;
  final String? subtaskTypeId;
  final String? assigneeAccountId;
  final String? transitionId;
  final String? assigneeSearch;
  final int assigneeStartAt;

  Map<String, dynamic> toJson() => {
    'actionIndex': actionIndex,
    if (issueTypeId != null) 'issueTypeId': issueTypeId,
    if (subtaskTypeId != null) 'subtaskTypeId': subtaskTypeId,
    if (assigneeAccountId != null) 'assigneeAccountId': assigneeAccountId,
    if (transitionId != null) 'transitionId': transitionId,
    if (assigneeSearch != null) 'assigneeSearch': assigneeSearch,
    if (assigneeStartAt != 0) 'assigneeStartAt': assigneeStartAt,
  };
}

class JiraMetadataRequest {
  JiraMetadataRequest({
    required this.expectedRevision,
    required List<JiraMetadataChoice> choices,
  }) : choices = List.unmodifiable(choices) {
    if (expectedRevision < 1 ||
        expectedRevision > 20 ||
        choices.length > 20 ||
        choices.map((c) => c.actionIndex).toSet().length != choices.length) {
      throw const FormatException('Invalid Jira metadata request.');
    }
  }

  final int expectedRevision;
  final List<JiraMetadataChoice> choices;

  Map<String, dynamic> toJson() => {
    'expectedRevision': expectedRevision,
    'choices': choices.map((c) => c.toJson()).toList(),
  };
}

class JiraConfirmationRequest {
  JiraConfirmationRequest({
    required this.metadata,
    required this.reviewToken,
    required this.confirmed,
    this.explicitConfirmationText,
  }) {
    if (!confirmed || reviewToken.trim().isEmpty || reviewToken.length > 4096) {
      throw const FormatException('Explicit review confirmation is required.');
    }
  }

  final JiraMetadataRequest metadata;
  final String reviewToken;
  final bool confirmed;
  final String? explicitConfirmationText;

  Map<String, dynamic> toJson() => {
    ...metadata.toJson(),
    'reviewToken': reviewToken,
    'confirmed': confirmed,
    if (explicitConfirmationText != null)
      'explicitConfirmationText': explicitConfirmationText,
  };
}
