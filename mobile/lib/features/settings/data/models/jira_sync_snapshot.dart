enum JiraHistoricalSyncStatus {
  notStarted,
  running,
  completed,
  failed,
  unknown;

  static JiraHistoricalSyncStatus fromJson(Object? value) {
    return switch (value) {
      'NotStarted' => notStarted,
      'Running' => running,
      'Completed' => completed,
      'Failed' => failed,
      _ => unknown,
    };
  }

  String get label => switch (this) {
    notStarted => 'Not started',
    running => 'In progress',
    completed => 'Completed',
    failed => 'Failed',
    unknown => 'Unknown',
  };
}

/// A server snapshot, separate from the OAuth connection and AI readiness.
class JiraSyncSnapshot {
  final JiraHistoricalSyncStatus syncStatus;
  final DateTime? lastSyncedAt;
  final bool? webhookRegistered;
  final DateTime? aiImportPublishedAt;

  const JiraSyncSnapshot({
    required this.syncStatus,
    this.lastSyncedAt,
    this.webhookRegistered,
    this.aiImportPublishedAt,
  });

  factory JiraSyncSnapshot.fromJson(Map<String, dynamic> json) {
    return JiraSyncSnapshot(
      syncStatus: JiraHistoricalSyncStatus.fromJson(json['syncStatus']),
      lastSyncedAt: _parseDate(json['lastSyncedAt']),
      webhookRegistered: json['webhookRegistered'] is bool
          ? json['webhookRegistered'] as bool
          : null,
      // The legacy field is also a publication watermark, not AI completion.
      aiImportPublishedAt: _parseDate(
        json.containsKey('aiImportPublishedAt')
            ? json['aiImportPublishedAt']
            : json['aiImportCompletedAt'],
      ),
    );
  }

  static DateTime? _parseDate(Object? value) =>
      value is String ? DateTime.tryParse(value) : null;
}
