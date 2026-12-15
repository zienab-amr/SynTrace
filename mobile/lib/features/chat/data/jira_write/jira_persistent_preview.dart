class JiraPersistentPreview {
  JiraPersistentPreview._({
    required this.id,
    required this.revision,
    required this.projectId,
    required this.expiresAtUtc,
    required this.data,
    this.createdAtUtc,
  });

  final String id;
  final int revision;
  final String projectId;
  final DateTime? createdAtUtc;
  final DateTime expiresAtUtc;
  final Map<String, dynamic> data;

  factory JiraPersistentPreview.fromJson(Map<String, dynamic> json) {
    final id = json['previewId'];
    final revision = json['revision'];
    final projectId = json['projectId'];
    final expiration = json['expiresAtUtc'];
    final created = json['createdAtUtc'];

    if (json['contractVersion'] != 1 ||
        json['status'] != 'preview' ||
        json['persisted'] != true ||
        json['executionEnabled'] != false ||
        id is! String ||
        !RegExp(
          r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
        ).hasMatch(id) ||
        revision is! int ||
        revision < 1 ||
        revision > 20 ||
        projectId is! String ||
        projectId.isEmpty ||
        expiration is! String ||
        json['actions'] is! List ||
        (json['actions'] as List).isEmpty) {
      throw const FormatException('Invalid persistent Jira preview.');
    }

    final expiry = DateTime.tryParse(expiration)?.toUtc();

    if (expiry == null) {
      throw const FormatException('Invalid preview expiration.');
    }

    final createdAt = created is String
        ? DateTime.tryParse(created)?.toUtc()
        : null;

    if (createdAt != null && !expiry.isAfter(createdAt)) {
      throw const FormatException('Invalid preview lifetime.');
    }

    return JiraPersistentPreview._(
      id: id,
      revision: revision,
      projectId: projectId,
      expiresAtUtc: expiry,
      createdAtUtc: createdAt,
      data: Map.unmodifiable(json),
    );
  }

  bool isExpiredAt(DateTime now) => !expiresAtUtc.isAfter(now.toUtc());

  bool get isExpired => isExpiredAt(DateTime.now());

  bool get canRevise => !isExpired && revision < 20;

  bool get canDiscard => !isExpired;

  Duration remainingAt(DateTime now) {
    final remaining = expiresAtUtc.difference(now.toUtc());

    return remaining.isNegative ? Duration.zero : remaining;
  }

  JiraPersistentPreview acceptRevision(Map<String, dynamic> response) {
    final next = JiraPersistentPreview.fromJson(response);

    if (next.id != id ||
        next.projectId != projectId ||
        next.revision != revision + 1 ||
        next.expiresAtUtc != expiresAtUtc) {
      throw const FormatException('Unexpected persistent preview revision.');
    }

    return next;
  }
}
