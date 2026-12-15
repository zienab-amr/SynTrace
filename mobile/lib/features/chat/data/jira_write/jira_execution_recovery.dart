class JiraExecutionRecovery {
  const JiraExecutionRecovery._({
    required this.previewId,
    required this.revision,
    required this.stepIndex,
    required this.observation,
    required this.executionEnabled,
  });

  final String previewId;
  final int revision;
  final int stepIndex;
  final String observation;
  final bool executionEnabled;

  static const observations = {
    'attemptStillActive',
    'recoveredNotSent',
    'rearmedNotSent',
    'reconciled',
    'notObserved',
    'multipleCandidates',
    'candidateMismatch',
    'lookupIncomplete',
    'lookupUnavailable',
    'manualReviewRequired',
    'alreadySucceeded',
    'noChange',
  };

  factory JiraExecutionRecovery.fromJson(
    Map<String, dynamic> json, {
    required String expectedPreviewId,
    required int expectedRevision,
    required int expectedStepIndex,
  }) {
    final observation = json['observation'];

    if (expectedRevision < 2 ||
        expectedRevision > 21 ||
        expectedStepIndex < 0 ||
        expectedStepIndex >= 20 ||
        json['contractVersion'] != 1 ||
        json['previewId'] != expectedPreviewId ||
        json['revision'] != expectedRevision ||
        json['stepIndex'] != expectedStepIndex ||
        json['executionEnabled'] is! bool ||
        !observations.contains(observation)) {
      throw const FormatException('Unexpected Jira recovery response.');
    }

    return JiraExecutionRecovery._(
      previewId: expectedPreviewId,
      revision: expectedRevision,
      stepIndex: expectedStepIndex,
      observation: observation as String,
      executionEnabled: json['executionEnabled'] as bool,
    );
  }

  String get message => switch (observation) {
    'attemptStillActive' =>
      'The attempt is still active or within its recovery grace period.',
    'recoveredNotSent' =>
      'The server verified that the operation was not sent.',
    'rearmedNotSent' =>
      'The unsent step was prepared again. Nothing was executed.',
    'reconciled' => 'The server reconciled the previous execution outcome.',
    'notObserved' =>
      'No matching result was observed. The outcome remains uncertain.',
    'multipleCandidates' =>
      'Multiple possible Jira results were found. Manual review is required.',
    'candidateMismatch' =>
      'The observed Jira result does not match the recorded operation.',
    'lookupIncomplete' =>
      'The reconciliation lookup was incomplete. The outcome remains uncertain.',
    'lookupUnavailable' => 'Reconciliation is currently unavailable.',
    'manualReviewRequired' =>
      'Manual review is required. Do not repeat the operation.',
    'alreadySucceeded' => 'The step was already recorded as successful.',
    'noChange' => 'No recovery state change was made.',
    _ => 'Recovery status unavailable.',
  };
}
