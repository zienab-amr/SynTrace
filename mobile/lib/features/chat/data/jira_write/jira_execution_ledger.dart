import 'jira_execution_state.dart';
import 'jira_prepared_execution.dart';

class JiraExecutionLedgerStep {
  const JiraExecutionLedgerStep({
    required this.step,
    required this.state,
    required this.createdAtUtc,
    this.attemptStartedAtUtc,
    this.completedAtUtc,
    this.resultIssueKey,
    this.resultCommentId,
    this.httpStatus,
    this.recoveryEligible = false,
  });

  final JiraPreparedStep step;
  final String state;
  final DateTime createdAtUtc;
  final DateTime? attemptStartedAtUtc;
  final DateTime? completedAtUtc;
  final String? resultIssueKey;
  final String? resultCommentId;
  final int? httpStatus;
  final bool recoveryEligible;

  static DateTime? _date(Object? value) {
    if (value == null) return null;

    if (value is! String) {
      throw const FormatException('Invalid execution timestamp.');
    }

    final parsed = DateTime.tryParse(value);

    if (parsed == null) {
      throw const FormatException('Invalid execution timestamp.');
    }

    return parsed.toUtc();
  }

  factory JiraExecutionLedgerStep.fromJson(Map json) {
    final state = json['state'];
    final created = _date(json['createdAtUtc']);
    final started = _date(json['attemptStartedAtUtc']);
    final completed = _date(json['completedAtUtc']);
    final issue = json['resultIssueKey'];
    final comment = json['resultCommentId'];
    final status = json['httpStatus'];
    final eligible = json['recoveryEligible'];

    if ((json.containsKey('recoveryEligible') && eligible is! bool) ||
        (eligible == true &&
            (!const {'claimed', 'sending'}.contains(state) ||
                started == null))) {
      throw const FormatException('Invalid recovery eligibility.');
    }

    if (!JiraExecutionState.stepStates.contains(state) ||
        created == null ||
        (issue != null && issue is! String) ||
        (comment != null && comment is! String) ||
        (status != null && (status is! int || status < 100 || status > 599)) ||
        (started != null && started.isBefore(created)) ||
        (completed != null && completed.isBefore(created)) ||
        (started != null && completed != null && completed.isBefore(started))) {
      throw const FormatException('Invalid execution ledger step.');
    }

    if (state == 'pending' &&
        (started != null ||
            completed != null ||
            issue != null ||
            comment != null ||
            status != null)) {
      throw const FormatException('Unexpected pending step outcome.');
    }

    return JiraExecutionLedgerStep(
      step: JiraPreparedStep.fromJson(json),
      state: state as String,
      createdAtUtc: created,
      attemptStartedAtUtc: started,
      completedAtUtc: completed,
      resultIssueKey: issue as String?,
      resultCommentId: comment as String?,
      httpStatus: status as int?,
      recoveryEligible: eligible == true,
    );
  }
}

class JiraExecutionLedger {
  const JiraExecutionLedger._({
    required this.previewId,
    required this.projectId,
    required this.projectKey,
    required this.revision,
    required this.state,
    required this.executionState,
    required this.executed,
    required this.steps,
    this.planFingerprint,
    required this.historicalOnly,
    required this.executionEnabled,
  });

  final String previewId;
  final String projectId;
  final String projectKey;
  final int revision;
  final String state;
  final String executionState;
  final bool executed;
  final String? planFingerprint;
  final bool historicalOnly;
  final bool executionEnabled;
  final List<JiraExecutionLedgerStep> steps;

  bool get isStaged => state == 'staged';

  bool get requiresReconciliation => executionState == 'requiresReconciliation';

  int get succeededCount =>
      steps.where((entry) => entry.state == 'succeeded').length;

  int get pendingCount =>
      steps.where((entry) => entry.state == 'pending').length;

  int get unknownCount =>
      steps.where((entry) => entry.state == 'unknown').length;

  factory JiraExecutionLedger.fromJson(
    Map<String, dynamic> json, {
    required String expectedPreviewId,
    required String expectedProjectId,
    required int expectedRevision,
  }) {
    final state = json['state'];
    final executionState = json['executionState'];
    final rawSteps = json['steps'];
    final fingerprint = json['planFingerprint'];
    final projectKey = json['projectKey'];
    final historical = json['historicalOnly'];
    final dispatchEnabled = json['executionEnabled'];

    if (json.containsKey('historicalOnly') && historical is! bool) {
      throw const FormatException('Invalid historical ledger flag.');
    }

    final historicalOnly = historical == true;

    if (expectedRevision < 2 ||
        expectedRevision > 21 ||
        json['contractVersion'] != 1 ||
        json['previewId'] != expectedPreviewId ||
        json['projectId'] != expectedProjectId ||
        json['revision'] != expectedRevision ||
        dispatchEnabled is! bool ||
        (historicalOnly && dispatchEnabled) ||
        json['executed'] is! bool ||
        !JiraExecutionState.executionStates.contains(executionState) ||
        projectKey is! String ||
        projectKey.trim().isEmpty ||
        !const {'notStaged', 'staged'}.contains(state) ||
        rawSteps is! List ||
        rawSteps.length > 20) {
      throw const FormatException('Unexpected Jira execution ledger.');
    }

    final staged = state == 'staged';

    if (json['persisted'] != staged ||
        (historicalOnly && fingerprint != null) ||
        (staged && rawSteps.isEmpty) ||
        (staged &&
            !historicalOnly &&
            (fingerprint is! String || fingerprint.trim().isEmpty)) ||
        (!staged && (rawSteps.isNotEmpty || fingerprint != null))) {
      throw const FormatException('Invalid execution persistence.');
    }

    final steps = rawSteps.map((item) {
      if (item is! Map) {
        throw const FormatException('Invalid execution ledger step.');
      }

      return JiraExecutionLedgerStep.fromJson(item);
    }).toList();

    for (var i = 0; i < steps.length; i++) {
      final step = steps[i].step;

      if (historicalOnly &&
          (step.issueKey != null ||
              steps[i].resultIssueKey != null ||
              steps[i].resultCommentId != null)) {
        throw const FormatException(
          'Historical execution identifiers must be redacted.',
        );
      }

      if (step.stepIndex != i) {
        throw const FormatException('Invalid execution step order.');
      }

      final parent = step.parentStepIndex;

      if (parent != null &&
          steps[parent].step.actionIndex != step.actionIndex) {
        throw const FormatException('Invalid execution dependency.');
      }
    }

    final aggregate = JiraExecutionState.aggregate(
      steps.map((step) => step.state),
    );

    if (executionState != aggregate ||
        json['executed'] != (aggregate == 'succeeded')) {
      throw const FormatException('Inconsistent execution outcome.');
    }

    return JiraExecutionLedger._(
      previewId: expectedPreviewId,
      projectId: expectedProjectId,
      projectKey: projectKey,
      revision: expectedRevision,
      state: state as String,
      executionState: executionState as String,
      executed: json['executed'] as bool,
      planFingerprint: fingerprint as String?,
      historicalOnly: historicalOnly,
      executionEnabled: dispatchEnabled,
      steps: List.unmodifiable(steps),
    );
  }
}
