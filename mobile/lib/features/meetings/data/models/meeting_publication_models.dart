import 'dart:convert';

import 'package:uuid/uuid.dart';

Map<String, dynamic> publicationObject(Object? value) {
  if (value is! Map) throw const FormatException('Invalid publication object.');
  return Map<String, dynamic>.from(value);
}

List<dynamic> _list(Object? value) {
  if (value is! List) throw const FormatException('Invalid publication list.');
  return value;
}

String _text(Object? value) {
  if (value is! String || value.trim().isEmpty) {
    throw const FormatException('Invalid publication text.');
  }
  return value;
}

String? _optionalText(Object? value) {
  if (value == null) return null;
  if (value is! String) {
    throw const FormatException('Invalid publication text.');
  }
  return value;
}

bool _flag(Object? value) {
  if (value is! bool) throw const FormatException('Invalid publication flag.');
  return value;
}

int _integer(Object? value, int min, int max) {
  if (value is! int || value < min || value > max) {
    throw const FormatException('Invalid publication number.');
  }
  return value;
}

String publicationIdentifier(String value) {
  if (value.length > 200 ||
      value == '.' ||
      value == '..' ||
      !RegExp(r'^[A-Za-z0-9_.:-]+$').hasMatch(value)) {
    throw const FormatException('Invalid publication identifier.');
  }
  return value;
}

String publicationUuid(Object? value) {
  final id = _text(value).toLowerCase();
  if (!RegExp(
        r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
      ).hasMatch(id) ||
      id == '00000000-0000-0000-0000-000000000000') {
    throw const FormatException('Invalid publication request identity.');
  }
  return id;
}

String publicationFingerprint(Object? value) {
  final text = _text(value);
  if (text.length != 64 || !RegExp(r'^[A-F0-9]{64}$').hasMatch(text)) {
    throw const FormatException('Invalid publication fingerprint.');
  }
  return text;
}

String? _typeId(Object? value) {
  if (value == null) return null;
  final id = _text(value);
  if (id.length > 64 || !RegExp(r'^[0-9]+$').hasMatch(id)) {
    throw const FormatException('Invalid Jira issue type.');
  }
  return id;
}

String _account(Object? value) {
  final id = _text(value);
  if (id.length > 255 || RegExp(r'[\s\x00-\x1f\x7f-\x9f]').hasMatch(id)) {
    throw const FormatException('Invalid Jira account.');
  }
  return id;
}

/// Stable for the same authorized operator and approved draft revision, even
/// after app restart. The server ledger, when present, is authoritative.
String meetingPublicationRequestId({
  required String tenantId,
  required String userId,
  required String meetingId,
  required String draftId,
  required int revision,
}) => const Uuid().v5(
  '6ba7b811-9dad-11d1-80b4-00c04fd430c8',
  jsonEncode([
    'syntrace:meeting-publication:v1',
    tenantId,
    userId,
    meetingId,
    draftId,
    revision,
  ]),
);

class MeetingPublicationChoice {
  MeetingPublicationChoice({
    required this.ordinal,
    String? accountId,
    this.search,
    this.startAt = 0,
  }) : accountId = accountId == null ? null : _account(accountId) {
    _integer(ordinal, 0, 49);
    if (startAt < 0 ||
        startAt > 950 ||
        startAt % 50 != 0 ||
        (search != null &&
            (search!.length > 255 ||
                RegExp(r'[\x00-\x1f\x7f-\x9f]').hasMatch(search!))) ||
        (this.accountId != null && (search != null || startAt != 0))) {
      throw const FormatException('Invalid assignee search or selection.');
    }
  }
  final int ordinal;
  final String? accountId;
  final String? search;
  final int startAt;
  Map<String, dynamic> toJson() => {
    'ordinal': ordinal,
    if (accountId != null) 'accountId': accountId,
    if (search != null) 'search': search,
    'startAt': startAt,
  };
}

class MeetingPublicationRequest {
  MeetingPublicationRequest({
    required this.expectedRevision,
    required String requestId,
    String? parentIssueTypeId,
    String? subtaskIssueTypeId,
    String? payloadFingerprint,
    List<MeetingPublicationChoice> choices = const [],
  }) : requestId = publicationUuid(requestId),
       parentIssueTypeId = _typeId(parentIssueTypeId),
       subtaskIssueTypeId = _typeId(subtaskIssueTypeId),
       payloadFingerprint = payloadFingerprint == null
           ? null
           : publicationFingerprint(payloadFingerprint),
       choices = List.unmodifiable(choices) {
    _integer(expectedRevision, 0, 2147483647);
    if (choices.length > 50 ||
        choices.map((c) => c.ordinal).toSet().length != choices.length) {
      throw const FormatException('Duplicate or invalid assignee ordinals.');
    }
  }
  final int expectedRevision;
  final String requestId;
  final String? parentIssueTypeId, subtaskIssueTypeId, payloadFingerprint;
  final List<MeetingPublicationChoice> choices;
  Map<String, dynamic> toJson() => {
    'expectedRevision': expectedRevision,
    'requestId': requestId,
    if (parentIssueTypeId != null) 'parentIssueTypeId': parentIssueTypeId,
    if (subtaskIssueTypeId != null) 'subtaskIssueTypeId': subtaskIssueTypeId,
    if (payloadFingerprint != null) 'payloadFingerprint': payloadFingerprint,
    if (choices.isNotEmpty)
      'assigneeChoices': choices.map((c) => c.toJson()).toList(),
  };
}

class MeetingPublicationOption {
  const MeetingPublicationOption(this.id, this.name);
  final String id, name;
}

List<MeetingPublicationOption> _options(
  Object? value, {
  bool accounts = false,
}) {
  final options = _list(value).map((raw) {
    final m = publicationObject(raw);
    return MeetingPublicationOption(
      accounts ? _account(m['accountId']) : _typeId(m['id'])!,
      _text(m[accounts ? 'displayName' : 'name']),
    );
  }).toList();
  if (options.map((o) => o.id).toSet().length != options.length) {
    throw const FormatException('Duplicate publication options.');
  }
  return List.unmodifiable(options);
}

class MeetingPublicationSubtask {
  const MeetingPublicationSubtask(
    this.ordinal,
    this.title,
    this.tag,
    this.assignee,
  );
  final int ordinal;
  final String title;
  final String? tag, assignee;
}

class MeetingPublicationAssignees {
  const MeetingPublicationAssignees(
    this.ordinal,
    this.suggestedName,
    this.selectedAccountId,
    this.options,
    this.nextStartAt,
    this.searchLimited,
  );
  final int ordinal;
  final String? suggestedName, selectedAccountId;
  final List<MeetingPublicationOption> options;
  final int? nextStartAt;
  final bool searchLimited;
}

class MeetingPublicationBlocker {
  const MeetingPublicationBlocker(this.code, this.field, this.detail);
  final String code;
  final String? field, detail;
  String get message => switch (code) {
    'issueTypeSelectionRequired' => 'Select a parent Jira issue type.',
    'subtaskTypeSelectionRequired' => 'Select a Jira subtask issue type.',
    'subtaskAssigneeResolutionRequired' =>
      'Select the Jira account explicitly for the subtask.',
    'assigneeNotCurrentlyAssignable' =>
      'The selected account is not currently assignable.',
    'createFieldNotSettable' => 'A required Jira creation field cannot be set.',
    _ => code,
  };
}

class MeetingPublicationPreparation {
  const MeetingPublicationPreparation._({
    required this.request,
    required this.meetingId,
    required this.draftId,
    required this.projectKey,
    required this.title,
    required this.description,
    required this.acceptance,
    required this.subtasks,
    required this.parentId,
    required this.subtaskId,
    required this.parentTypes,
    required this.subtaskTypes,
    required this.assignees,
    required this.blockers,
    required this.fingerprint,
    required this.ready,
    required this.publicationEnabled,
  });
  final MeetingPublicationRequest request;
  final String meetingId, draftId, projectKey, title;
  final String? description, parentId, subtaskId, fingerprint;
  final List<String> acceptance;
  final List<MeetingPublicationSubtask> subtasks;
  final List<MeetingPublicationOption> parentTypes, subtaskTypes;
  final List<MeetingPublicationAssignees> assignees;
  final List<MeetingPublicationBlocker> blockers;
  final bool ready, publicationEnabled;

  factory MeetingPublicationPreparation.fromJson(
    Map<String, dynamic> m, {
    required String meetingId,
    required String draftId,
    required MeetingPublicationRequest request,
  }) {
    if (m['contractVersion'] != 1 ||
        m['meetingId'] != meetingId ||
        m['draftId'] != draftId ||
        m['expectedRevision'] != request.expectedRevision ||
        publicationUuid(m['requestId']) != request.requestId ||
        m['published'] != false) {
      throw const FormatException('Unexpected publication preparation scope.');
    }
    final subtasks = _list(m['subtasks']).map((raw) {
      final child = publicationObject(raw);
      return MeetingPublicationSubtask(
        _integer(child['ordinal'], 0, 49),
        _text(child['title']),
        _optionalText(child['tag']),
        _optionalText(child['assignee']),
      );
    }).toList();
    if (subtasks.length > 50 ||
        subtasks.asMap().entries.any((e) => e.key != e.value.ordinal)) {
      throw const FormatException('Invalid subtask ordinals.');
    }
    final selected = {
      for (final c in request.choices)
        if (c.accountId != null) c.ordinal: c.accountId,
    };
    if (request.choices.any((c) => c.ordinal >= subtasks.length)) {
      throw const FormatException('Unknown assignee ordinal.');
    }
    final assignees = _list(m['subtaskAssignees']).map((raw) {
      final a = publicationObject(raw);
      final ordinal = _integer(a['ordinal'], 0, subtasks.length - 1);
      final account = a['selectedAccountId'] == null
          ? null
          : _account(a['selectedAccountId']);
      final options = _options(a['options'], accounts: true);
      if (account != null &&
          (selected[ordinal] != account ||
              !options.any((o) => o.id == account))) {
        throw const FormatException('Unexpected assignee selection.');
      }
      final next = a['nextStartAt'] == null
          ? null
          : _integer(a['nextStartAt'], 50, 950);
      if (next != null && next % 50 != 0) {
        throw const FormatException('Invalid assignee page.');
      }
      return MeetingPublicationAssignees(
        ordinal,
        _optionalText(a['suggestedName']),
        account,
        options,
        next,
        _flag(a['searchLimited']),
      );
    }).toList();
    if (assignees.map((a) => a.ordinal).toSet().length != assignees.length) {
      throw const FormatException('Duplicate assignee ordinal.');
    }
    final blockers = _list(m['blockers']).map((raw) {
      final b = publicationObject(raw);
      return MeetingPublicationBlocker(
        _text(b['code']),
        _optionalText(b['field']),
        _optionalText(b['detail']),
      );
    }).toList();
    final parent = _typeId(m['parentIssueTypeId']);
    final subtask = _typeId(m['subtaskIssueTypeId']);
    final parentTypes = _options(m['parentIssueTypes']);
    final subtaskTypes = _options(m['subtaskIssueTypes']);
    final ready = _flag(m['readyForStaging']);
    final fingerprint = m['payloadFingerprint'] == null
        ? null
        : publicationFingerprint(m['payloadFingerprint']);
    if (ready != blockers.isEmpty ||
        ready != (fingerprint != null) ||
        (ready &&
            (parent == null ||
                (subtasks.isNotEmpty && subtask == null) ||
                assignees.any((a) => a.selectedAccountId == null) ||
                selected.entries.any(
                  (e) => !assignees.any(
                    (a) => a.ordinal == e.key && a.selectedAccountId == e.value,
                  ),
                )))) {
      throw const FormatException('Inconsistent publication preparation.');
    }
    return MeetingPublicationPreparation._(
      request: request,
      meetingId: meetingId,
      draftId: draftId,
      projectKey: _text(m['projectKey']),
      title: _text(m['title']),
      description: _optionalText(m['description']),
      acceptance: List.unmodifiable(_list(m['acceptance']).map(_text)),
      subtasks: List.unmodifiable(subtasks),
      parentId: parent,
      subtaskId: subtask,
      parentTypes: parentTypes,
      subtaskTypes: subtaskTypes,
      assignees: List.unmodifiable(assignees),
      blockers: List.unmodifiable(blockers),
      fingerprint: fingerprint,
      ready: ready,
      publicationEnabled: _flag(m['publicationEnabled']),
    );
  }

  MeetingPublicationRequest stageRequest() {
    if (!ready || fingerprint == null) {
      throw StateError('Preparation is incomplete.');
    }
    return MeetingPublicationRequest(
      expectedRevision: request.expectedRevision,
      requestId: request.requestId,
      parentIssueTypeId: parentId,
      subtaskIssueTypeId: subtaskId,
      payloadFingerprint: fingerprint,
      choices: [
        for (final a in assignees)
          if (a.selectedAccountId != null)
            MeetingPublicationChoice(
              ordinal: a.ordinal,
              accountId: a.selectedAccountId,
            ),
      ],
    );
  }
}

class MeetingPublicationStep {
  const MeetingPublicationStep(
    this.index,
    this.parentIndex,
    this.operation,
    this.state,
    this.resultIssueKey,
    this.httpStatus,
    this.attemptStartedAt,
    this.completedAt,
    this.recoveryEligible,
  );
  final int index;
  final int? parentIndex, httpStatus;
  final String operation, state;
  final String? resultIssueKey;
  final DateTime? attemptStartedAt, completedAt;
  final bool recoveryEligible;
  static const states = {
    'pending',
    'claimed',
    'sending',
    'succeeded',
    'rejected',
    'notSent',
    'unknown',
  };
  static DateTime? _date(Object? value) {
    if (value == null) return null;
    final date = DateTime.tryParse(_text(value));
    if (date == null) throw const FormatException('Invalid attempt time.');
    return date.toUtc();
  }

  factory MeetingPublicationStep.fromJson(Map<String, dynamic> m) {
    final index = _integer(m['stepIndex'], 0, 50);
    final parent = m['parentStepIndex'] == null
        ? null
        : _integer(m['parentStepIndex'], 0, 49);
    final state = _text(m['state']);
    final operation = _text(m['operation']);
    final eligible = _flag(m['recoveryEligible']);
    final started = _date(m['attemptStartedAtUtc']);
    final completed = _date(m['completedAtUtc']);
    final key = _optionalText(m['resultIssueKey']);
    final http = m['httpStatus'] == null
        ? null
        : _integer(m['httpStatus'], 100, 599);
    if (!states.contains(state) ||
        (index == 0
            ? parent != null || operation != 'create'
            : parent != 0 || operation != 'createSubtask') ||
        (eligible &&
            (!{'claimed', 'sending', 'unknown', 'notSent'}.contains(state) ||
                started == null)) ||
        (state == 'pending' &&
            (started != null ||
                completed != null ||
                key != null ||
                http != null)) ||
        (started != null && completed != null && completed.isBefore(started)) ||
        (state == 'succeeded' && (key == null || key.trim().isEmpty))) {
      throw const FormatException('Invalid publication step.');
    }
    return MeetingPublicationStep(
      index,
      parent,
      operation,
      state,
      key,
      http,
      started,
      completed,
      eligible,
    );
  }
}

class MeetingPublicationStatus {
  const MeetingPublicationStatus._(
    this.publicationId,
    this.meetingId,
    this.draftId,
    this.revision,
    this.requestId,
    this.fingerprint,
    this.state,
    this.enabled,
    this.published,
    this.synced,
    this.jiraKey,
    this.subtaskKeys,
    this.steps,
  );
  final String publicationId, meetingId, draftId, requestId, fingerprint, state;
  final int revision;
  final bool enabled, published, synced;
  final String? jiraKey;
  final List<String> subtaskKeys;
  final List<MeetingPublicationStep> steps;
  bool get completionPending => published && !synced;
  static String aggregate(List<String> states, bool synced) {
    if (states.isEmpty) {
      throw const FormatException('Empty publication ledger.');
    }
    if (states.every((s) => s == 'succeeded')) {
      return synced ? 'completed' : 'completionPending';
    }
    if (states.contains('unknown')) return 'outcomeUnknown';
    if (states.any((s) => s == 'claimed' || s == 'sending')) {
      return 'inProgress';
    }
    if (states.contains('succeeded')) return 'partial';
    if (states.any((s) => s == 'rejected' || s == 'notSent')) return 'stopped';
    return 'staged';
  }

  factory MeetingPublicationStatus.fromJson(
    Map<String, dynamic> m, {
    required String meetingId,
    required String draftId,
  }) {
    if (m['contractVersion'] != 1 ||
        m['meetingId'] != meetingId ||
        m['draftId'] != draftId) {
      throw const FormatException('Unexpected publication status scope.');
    }
    final steps = _list(m['steps'])
        .map((x) => MeetingPublicationStep.fromJson(publicationObject(x)))
        .toList();
    final published = _flag(m['published']);
    final synced = _flag(m['aiCompletionSynced']);
    final state = _text(m['state']);
    if (steps.isEmpty ||
        steps.length > 51 ||
        steps.asMap().entries.any((e) => e.key != e.value.index) ||
        published != steps.every((s) => s.state == 'succeeded') ||
        (synced && !published) ||
        state != aggregate(steps.map((s) => s.state).toList(), synced)) {
      throw const FormatException('Inconsistent publication ledger.');
    }
    final jiraKey = _optionalText(m['jiraKey']);
    final keys = _list(m['subtaskKeys']).map(_text).toList();
    final expectedKeys = steps
        .skip(1)
        .where((s) => s.state == 'succeeded')
        .map((s) => s.resultIssueKey!)
        .toList();
    if (jiraKey != steps.first.resultIssueKey ||
        jsonEncode(keys) != jsonEncode(expectedKeys)) {
      throw const FormatException('Inconsistent publication issue results.');
    }
    return MeetingPublicationStatus._(
      publicationUuid(m['publicationId']),
      meetingId,
      draftId,
      _integer(m['approvedRevision'], 0, 2147483647),
      publicationUuid(m['requestId']),
      publicationFingerprint(m['payloadFingerprint']),
      state,
      _flag(m['publicationEnabled']),
      published,
      synced,
      jiraKey,
      List.unmodifiable(keys),
      List.unmodifiable(steps),
    );
  }
  Map<String, dynamic> identityJson() => {
    'expectedRevision': revision,
    'requestId': requestId,
    'payloadFingerprint': fingerprint,
  };
  bool matches(MeetingPublicationRequest request) =>
      revision == request.expectedRevision &&
      requestId == request.requestId &&
      fingerprint == request.payloadFingerprint;
  bool samePlan(MeetingPublicationStatus other) =>
      publicationId == other.publicationId &&
      meetingId == other.meetingId &&
      draftId == other.draftId &&
      revision == other.revision &&
      requestId == other.requestId &&
      fingerprint == other.fingerprint;
  // Only the first pending step can run. A gap, ambiguous attempt,
  // rejection or previously dispatched child must be reconciled first.
  bool canExecute(int index) =>
      enabled &&
      !published &&
      index >= 0 &&
      index < steps.length &&
      steps.take(index).every((step) => step.state == 'succeeded') &&
      steps.skip(index).every((step) => step.state == 'pending');

  bool canRecover(int index, {bool rearm = false}) {
    if (index < 0 || index >= steps.length || published) return false;
    if (index > 0 && steps.first.state != 'succeeded') return false;
    final step = steps[index];
    return rearm
        ? step.state == 'notSent' &&
              steps.take(index).every((s) => s.state == 'succeeded') &&
              steps.skip(index + 1).every((s) => s.state == 'pending')
        : step.state == 'unknown' ||
              (step.state != 'notSent' && step.recoveryEligible);
  }
}

String publicationRecoveryMessage(String observation) => switch (observation) {
  'attemptStillActive' =>
    'The attempt is still active or inside the five-minute recovery grace period.',
  'recoveredNotSent' => 'The server recorded that the operation was not sent.',
  'rearmedNotSent' =>
    'The unsent step was prepared again; no Jira issue was created.',
  'reconciled' =>
    'The server reconciled the earlier outcome. The ledger was updated.',
  'notObserved' =>
    'No matching result was observed. The outcome remains uncertain.',
  'multipleCandidates' =>
    'Multiple possible results were found. Manual review is needed.',
  'candidateMismatch' => 'The observed result did not match the stored plan.',
  'lookupIncomplete' =>
    'The lookup was incomplete. The outcome remains uncertain.',
  'lookupUnavailable' =>
    'The lookup is unavailable. Do not start a new publication.',
  'manualReviewRequired' =>
    'Manual review is required. Do not repeat the operation.',
  'alreadySucceeded' => 'The step was already recorded as successful.',
  'noChange' => 'No recovery state change was reported.',
  _ =>
    'Recovery observation could not be interpreted. Review the updated ledger.',
};

/// A parent webhook may arrive before the subtasks are finished.
bool canInspectPublication(Map<String, dynamic> draft) =>
    draft['status'] == 'approved' || draft['status'] == 'published';
