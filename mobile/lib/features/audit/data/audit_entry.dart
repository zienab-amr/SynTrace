class AuditDetails {
  final String? module;
  final List<String> added;
  final List<String> removed;

  AuditDetails({
    this.module,
    required List<String> added,
    required List<String> removed,
  }) : added = List.unmodifiable(added),
       removed = List.unmodifiable(removed);

  factory AuditDetails.fromJson(Object? raw) {
    if (raw is! Map) throw const FormatException('Invalid audit details.');
    return AuditDetails(
      module: _optionalString(raw['module']),
      added: _strings(raw['added']),
      removed: _strings(raw['removed']),
    );
  }

  static List<String> _strings(Object? raw) {
    if (raw == null) return const [];
    if (raw is! List || raw.any((item) => item is! String)) {
      throw const FormatException('Invalid audit change list.');
    }
    return raw.cast<String>();
  }
}

class AuditEntry {
  // Keep IDs opaque in the client; do not interpret an actor as a target.
  final int id;
  final String? employeeId;
  final String operation;
  final int statusCode;
  final DateTime occurredAtUtc;
  final String? targetType;
  final String? targetId;
  final AuditDetails? details;

  const AuditEntry({
    required this.id,
    this.employeeId,
    required this.operation,
    required this.statusCode,
    required this.occurredAtUtc,
    this.targetType,
    this.targetId,
    this.details,
  });

  factory AuditEntry.fromJson(Object? raw) {
    if (raw is! Map ||
        raw['id'] is! int ||
        raw['operation'] is! String ||
        raw['statusCode'] is! int ||
        raw['occurredAtUtc'] is! String) {
      throw const FormatException('Invalid audit entry.');
    }
    final date = DateTime.tryParse(raw['occurredAtUtc'] as String);
    if (date == null) throw const FormatException('Invalid audit date.');
    return AuditEntry(
      id: raw['id'] as int,
      employeeId: _optionalString(raw['employeeId']),
      operation: raw['operation'] as String,
      statusCode: raw['statusCode'] as int,
      occurredAtUtc: date.toUtc(),
      targetType: _optionalString(raw['targetType']),
      targetId: _optionalString(raw['targetId']),
      details: raw['details'] == null
          ? null
          : AuditDetails.fromJson(raw['details']),
    );
  }

  String get title => switch (operation) {
    'Authorization.RolePermissionsChanged' => 'Role permissions changed',
    'Authorization.EmployeeRolesChanged' => 'Employee roles changed',
    'POST api/meetings/live/{sessionId}/end' => 'End live meeting',
    'POST api/meetings/live' => 'Start live meeting',
    'POST api/meetings/{id}/review' => 'Review meeting',
    'POST api/meetings' => 'Create meeting',
    'PUT api/projects/{projectId}/jira' => 'Update project Jira connection',
    'PUT api/projects/{projectId}' => 'Update project',
    'PUT api/integrations/github/projects/{projectId}/repository' => 'Update project GitHub repository',
    'PUT api/projects/{projectId}/members/{employeeId}' => 'Update project member',
    _ => operation,
  };

  bool matchesSearch(String normalized, {required bool failedOnly, String? actor}) {
    if (actor != null && actor != employeeId) return false;
    if (failedOnly && statusCode >= 200 && statusCode < 300) return false;
    if (normalized.isEmpty) return true;
    return [title, operation, targetType, targetId, employeeId,
      details?.module, statusCode.toString(),
    ].any((field) => field?.toLowerCase().contains(normalized) ?? false);
  }

  String get changeType => switch (operation) {
    'Authorization.RolePermissionsChanged' => 'Permission keys',
    'Authorization.EmployeeRolesChanged' => 'Role IDs',
    _ => 'Changes',
  };
}

class AuditPage {
  final List<AuditEntry> items;
  final int? nextBeforeId;
  AuditPage({required List<AuditEntry> items, this.nextBeforeId})
    : items = List.unmodifiable(items);

  factory AuditPage.fromJson(Object? raw, {int? beforeId}) {
    if (raw is! Map ||
        raw['items'] is! List ||
        (raw['nextBeforeId'] != null && raw['nextBeforeId'] is! int)) {
      throw const FormatException('Invalid audit page.');
    }
    final items = (raw['items'] as List).map(AuditEntry.fromJson).toList();
    final cursor = raw['nextBeforeId'] as int?;
    int? previous = beforeId;
    for (final entry in items) {
      if (entry.id <= 0 || (previous != null && entry.id >= previous)) {
        throw const FormatException('Invalid audit page order.');
      }
      previous = entry.id;
    }
    if (cursor != null && (items.isEmpty || cursor != items.last.id)) {
      throw const FormatException('Invalid audit cursor.');
    }
    return AuditPage(items: items, nextBeforeId: cursor);
  }
}

String? _optionalString(Object? raw) {
  if (raw == null) return null;
  if (raw is! String) throw const FormatException('Invalid audit text field.');
  return raw;
}
