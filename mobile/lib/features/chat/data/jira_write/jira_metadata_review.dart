import 'package:flutter/foundation.dart';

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

  String? get targetSummary {
    final value = data['targetSummary'];

    return value is String && value.trim().isNotEmpty ? value : null;
  }

  DateTime? get targetUpdatedAt {
    final value = data['targetUpdatedAt'];

    return value is String ? DateTime.tryParse(value)?.toUtc() : null;
  }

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
    this.explicitConfirmationText,
    required this.reviewedActions,
    required this.totalActionsIncludingSubtasks,
    required this.creationCorrelationMarkerAdded,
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
  final String? explicitConfirmationText;
  final List<dynamic> reviewedActions;
  final int totalActionsIncludingSubtasks;
  final bool creationCorrelationMarkerAdded;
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

    final explicitText = json['explicitConfirmationText'];
    final reviewedActions = json['reviewedActions'];
    final total = json['totalActionsIncludingSubtasks'];
    final marker = json['creationCorrelationMarkerAdded'];

    if (marker != null && marker is! bool) {
      throw const FormatException('Invalid creation correlation marker.');
    }

    final hasCreation = actions.any((action) => action.operation == 'create');

    if (marker != null && marker != hasCreation) {
      throw const FormatException('Unexpected creation correlation marker.');
    }

    final expectedTotal = expectedActions.fold<int>(
      0,
      (count, action) =>
          count +
          1 +
          (action is Map && action['subtasks'] is List
              ? (action['subtasks'] as List).length
              : 0),
    );

    if (reviewedActions is! List ||
        !_sameJson(reviewedActions, expectedActions) ||
        total != expectedTotal ||
        total is! int ||
        total < 1 ||
        total > 20 ||
        json['deleteSubtasks'] != false ||
        (explicitText != null &&
            (explicitText is! String ||
                explicitText.trim().isEmpty ||
                explicitText.length > 255)) ||
        (available && elevated && explicitText == null) ||
        ((!available || !elevated) && explicitText != null)) {
      throw const FormatException('Invalid reviewed Jira operations.');
    }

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
            (hasBlockers ||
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
      explicitConfirmationText: explicitText as String?,
      reviewedActions: List.unmodifiable(reviewedActions),
      totalActionsIncludingSubtasks: total,
      creationCorrelationMarkerAdded: marker == true,
      reviewExpiresAtUtc: expires,
    );
  }

  bool canConfirmAt(DateTime now) =>
      confirmationAvailable &&
      state == 'readyForConfirmation' &&
      reviewToken != null &&
      reviewExpiresAtUtc?.isAfter(now.toUtc()) == true &&
      actions.every((action) => action.blockers.isEmpty);
}

bool _sameJson(Object? first, Object? second) {
  if (first is Map && second is Map) {
    return first.length == second.length &&
        first.keys.every(
          (key) =>
              second.containsKey(key) && _sameJson(first[key], second[key]),
        );
  }

  if (first is List && second is List) {
    return listEquals(
      first.map(_JsonValue.new).toList(),
      second.map(_JsonValue.new).toList(),
    );
  }

  return first == second;
}

class _JsonValue {
  const _JsonValue(this.value);
  final Object? value;

  @override
  bool operator ==(Object other) =>
      other is _JsonValue && _sameJson(value, other.value);

  @override
  int get hashCode => 0;
}
