class JiraMetadataOption {
  const JiraMetadataOption({
    required this.id,
    required this.name,
    this.destination,
  });

  final String id;
  final String name;
  final String? destination;

  factory JiraMetadataOption.fromJson(Map json) {
    final id = json['id'];
    final name = json['name'];

    if (id is! String || id.isEmpty || name is! String || name.isEmpty) {
      throw const FormatException('Invalid Jira metadata option.');
    }

    return JiraMetadataOption(
      id: id,
      name: name,
      destination: json['destination'] as String?,
    );
  }
}

class JiraActionMetadata {
  const JiraActionMetadata({
    required this.index,
    required this.operation,
    required this.data,
    this.issueKey,
  });

  final int index;
  final String operation;
  final String? issueKey;
  final Map<String, dynamic> data;

  factory JiraActionMetadata.fromJson(Map json) {
    final index = json['actionIndex'];
    final operation = json['operation'];

    if (index is! int ||
        index < 0 ||
        index >= 20 ||
        !const {
          'create',
          'edit',
          'assign',
          'comment',
          'transition',
          'delete',
        }.contains(operation) ||
        json['blockers'] is! List) {
      throw const FormatException('Invalid Jira action metadata.');
    }

    return JiraActionMetadata(
      index: index,
      operation: operation as String,
      issueKey: json['issueKey'] as String?,
      data: Map.unmodifiable(Map<String, dynamic>.from(json)),
    );
  }

  List<JiraMetadataOption> options(String key) {
    final raw = data[key];

    if (raw is! List) {
      throw const FormatException('Invalid Jira metadata options.');
    }

    final options = raw.map((item) {
      if (item is! Map) {
        throw const FormatException('Invalid metadata option.');
      }

      return JiraMetadataOption.fromJson(item);
    }).toList();

    if (options.map((item) => item.id).toSet().length != options.length) {
      throw const FormatException('Duplicate Jira metadata options.');
    }

    return List.unmodifiable(options);
  }

  List<Map<String, dynamic>> get blockers => List.unmodifiable(
    (data['blockers'] as List).map(
      (item) => Map<String, dynamic>.from(item as Map),
    ),
  );

  String? selected(String key) => data[key] as String?;

  int? get nextAssigneeStartAt => data['nextAssigneeStartAt'] as int?;

  String? get assigneeSearch => data['assigneeSearch'] as String?;
}

class JiraMetadataReview {
  const JiraMetadataReview._({
    required this.previewId,
    required this.projectId,
    required this.revision,
    required this.state,
    required this.actions,
    required this.confirmationAvailable,
    required this.requiresElevatedConfirmation,
    this.reviewToken,
    this.reviewExpiresAtUtc,
  });

  final String previewId;
  final String projectId;
  final int revision;
  final String state;
  final List<JiraActionMetadata> actions;
  final bool confirmationAvailable;
  final bool requiresElevatedConfirmation;
  final String? reviewToken;
  final DateTime? reviewExpiresAtUtc;

  factory JiraMetadataReview.fromJson(
    Map<String, dynamic> json, {
    required String expectedPreviewId,
    required String expectedProjectId,
    required int expectedRevision,
    required List<dynamic> expectedActions,
  }) {
    if (json['contractVersion'] != 1 ||
        json['previewId'] != expectedPreviewId ||
        json['projectId'] != expectedProjectId ||
        json['revision'] != expectedRevision ||
        json['executionEnabled'] != false ||
        json['persisted'] != false ||
        !const {'needsInput', 'readyForConfirmation'}.contains(json['state']) ||
        json['confirmationAvailable'] is! bool ||
        json['requiresExplicitBulkOrDestructiveConfirmation'] is! bool ||
        json['actions'] is! List) {
      throw const FormatException('Unexpected Jira metadata response.');
    }

    final actions = (json['actions'] as List).map((item) {
      if (item is! Map) {
        throw const FormatException('Invalid action metadata.');
      }

      return JiraActionMetadata.fromJson(item);
    }).toList();

    if (actions.length != expectedActions.length ||
        actions.isEmpty ||
        actions.length > 20 ||
        actions.map((action) => action.index).toSet().length !=
            actions.length) {
      throw const FormatException('Unexpected Jira metadata action count.');
    }

    for (final action in actions) {
      if (action.index >= expectedActions.length) {
        throw const FormatException('Unexpected Jira action index.');
      }

      final expected = expectedActions[action.index];

      if (expected is! Map ||
          expected['operation'] != action.operation ||
          expected['issueKey'] != action.issueKey) {
        throw const FormatException('Jira metadata target changed.');
      }
    }

    final available = json['confirmationAvailable'] as bool;

    final elevated =
        json['requiresExplicitBulkOrDestructiveConfirmation'] as bool;

    final token = json['reviewToken'] as String?;

    final expires = DateTime.tryParse(
      json['reviewExpiresAtUtc']?.toString() ?? '',
    )?.toUtc();

    final hasBlockers = actions.any((action) => action.blockers.isNotEmpty);

    final expectedElevated =
        actions.length > 1 ||
        actions.any((action) => action.operation == 'delete');

    if (elevated != expectedElevated ||
        (json['state'] == 'readyForConfirmation') == hasBlockers ||
        (available &&
            (elevated ||
                hasBlockers ||
                token == null ||
                token.trim().isEmpty ||
                token.length > 4096 ||
                expires == null)) ||
        (!available && (token != null || expires != null))) {
      throw const FormatException('Invalid Jira review authorization.');
    }

    return JiraMetadataReview._(
      previewId: expectedPreviewId,
      projectId: expectedProjectId,
      revision: expectedRevision,
      state: json['state'] as String,
      actions: List.unmodifiable(actions),
      confirmationAvailable: available,
      requiresElevatedConfirmation: elevated,
      reviewToken: token,
      reviewExpiresAtUtc: expires,
    );
  }

  bool canConfirmAt(DateTime now) =>
      confirmationAvailable &&
      !requiresElevatedConfirmation &&
      state == 'readyForConfirmation' &&
      reviewToken != null &&
      reviewExpiresAtUtc?.isAfter(now.toUtc()) == true &&
      actions.every((action) => action.blockers.isEmpty);
}
