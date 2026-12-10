class JiraConfirmedPreview {
  const JiraConfirmedPreview._(
    this.revision,
    this.reviewedRevision,
    this.confirmedAtUtc,
    this.expiresAtUtc,
  );
  final int revision;
  final int reviewedRevision;
  final DateTime confirmedAtUtc;
  final DateTime expiresAtUtc;

  factory JiraConfirmedPreview.fromJson(
    Map<String, dynamic> json, {
    required String expectedPreviewId,
    required String expectedProjectId,
    int? expectedRevision,
  }) {
    final reviewed = json['reviewedRevision'];
    final revision = json['revision'];
    final confirmed = DateTime.tryParse(
      json['confirmedAtUtc']?.toString() ?? '',
    );
    final expiry = DateTime.tryParse(json['expiresAtUtc']?.toString() ?? '');
    if (json['contractVersion'] != 1 ||
        json['status'] != 'confirmed' ||
        json['previewId'] != expectedPreviewId ||
        json['projectId'] != expectedProjectId ||
        reviewed is! int ||
        reviewed < 1 ||
        reviewed > 20 ||
        revision != reviewed + 1 ||
        (expectedRevision != null && reviewed != expectedRevision) ||
        json['persisted'] != true ||
        json['executionEnabled'] != false ||
        json['executed'] != false ||
        json['executionState'] != 'notStarted' ||
        confirmed == null ||
        expiry == null ||
        confirmed.isAfter(expiry)) {
      throw const FormatException('Invalid Jira confirmation receipt.');
    }
    return JiraConfirmedPreview._(
      reviewed + 1,
      reviewed,
      confirmed.toUtc(),
      expiry.toUtc(),
    );
  }
}
