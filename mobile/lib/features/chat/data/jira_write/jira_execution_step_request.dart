class JiraExecutionStepRequest {
  JiraExecutionStepRequest({
    required this.expectedRevision,
    required this.stepIndex,
    required this.planFingerprint,
  }) {
    if (expectedRevision < 2 || expectedRevision > 21) {
      throw const FormatException('Invalid confirmed execution revision.');
    }

    if (stepIndex < 0 || stepIndex >= 20) {
      throw const FormatException('Invalid execution step index.');
    }

    if (planFingerprint.length != 64 ||
        !RegExp(r'^[A-F0-9]{64}$').hasMatch(planFingerprint)) {
      throw const FormatException('Invalid execution plan fingerprint.');
    }
  }

  final int expectedRevision;
  final int stepIndex;
  final String planFingerprint;

  Map<String, dynamic> toJson() => {
    'expectedRevision': expectedRevision,
    'planFingerprint': planFingerprint,
  };
}
