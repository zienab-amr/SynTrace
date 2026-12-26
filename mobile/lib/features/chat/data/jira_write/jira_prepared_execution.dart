class JiraPreparedStep {
  const JiraPreparedStep({
    required this.stepIndex,
    required this.actionIndex,
    required this.operation,
    this.issueKey,
    this.parentStepIndex,
  });

  final int stepIndex;
  final int actionIndex;
  final String operation;
  final String? issueKey;
  final int? parentStepIndex;

  factory JiraPreparedStep.fromJson(Map json) {
    final index = json['stepIndex'];
    final actionIndex = json['actionIndex'];
    final operation = json['operation'];
    final parent = json['parentStepIndex'];
    final issueKey = json['issueKey'];

    if (index is! int ||
        index < 0 ||
        index >= 20 ||
        actionIndex is! int ||
        actionIndex < 0 ||
        actionIndex >= 20 ||
        operation is! String ||
        operation.trim().isEmpty ||
        (parent != null && (parent is! int || parent < 0 || parent >= index)) ||
        (issueKey != null && issueKey is! String)) {
      throw const FormatException('Invalid execution step.');
    }

    return JiraPreparedStep(
      stepIndex: index,
      actionIndex: actionIndex,
      operation: operation,
      issueKey: issueKey as String?,
      parentStepIndex: parent as int?,
    );
  }
}

class JiraPreparedExecution {
  const JiraPreparedExecution._({
    required this.previewId,
    required this.projectId,
    required this.revision,
    required this.planFingerprint,
    required this.steps,
    required this.executionEnabled,
  });

  final String previewId;
  final String projectId;
  final int revision;
  final String planFingerprint;
  final List<JiraPreparedStep> steps;
  final bool executionEnabled;

  factory JiraPreparedExecution.fromJson(
    Map<String, dynamic> json, {
    required String expectedPreviewId,
    required String expectedProjectId,
    required int expectedRevision,
  }) {
    if (expectedRevision < 2 ||
        expectedRevision > 21 ||
        json['contractVersion'] != 1 ||
        json['previewId'] != expectedPreviewId ||
        json['projectId'] != expectedProjectId ||
        json['revision'] != expectedRevision ||
        json['state'] != 'prepared' ||
        json['executionEnabled'] is! bool ||
        json['executed'] != false ||
        json['executionState'] != 'notStarted') {
      throw const FormatException('Unexpected execution preparation response.');
    }

    final fingerprint = json['planFingerprint'];
    final rawSteps = json['steps'];

    if (fingerprint is! String ||
        fingerprint.trim().isEmpty ||
        rawSteps is! List ||
        rawSteps.isEmpty ||
        rawSteps.length > 20) {
      throw const FormatException('Invalid execution plan.');
    }

    final steps = rawSteps.map((item) {
      if (item is! Map) {
        throw const FormatException('Invalid execution step.');
      }

      return JiraPreparedStep.fromJson(item);
    }).toList();

    for (var i = 0; i < steps.length; i++) {
      final step = steps[i];

      if (step.stepIndex != i) {
        throw const FormatException('Invalid execution step order.');
      }

      final parent = step.parentStepIndex;

      if (parent != null && steps[parent].actionIndex != step.actionIndex) {
        throw const FormatException('Invalid parent action.');
      }
    }

    return JiraPreparedExecution._(
      previewId: expectedPreviewId,
      projectId: expectedProjectId,
      revision: expectedRevision,
      planFingerprint: fingerprint,
      steps: List.unmodifiable(steps),
      executionEnabled: json['executionEnabled'] as bool,
    );
  }
}
