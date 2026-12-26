class PermissionRole {
  final String id;
  final String name;

  const PermissionRole({required this.id, required this.name});
}

/// Server-owned UI authorization hint, never a replacement for API authorization.
class PermissionSnapshot {
  final String companyId;
  final String employeeId;
  final bool isCompanyManager;
  bool get isCompanyAdmin => isCompanyManager;
  final List<PermissionRole> roles;
  final Set<String> permissions;
  final String revision;

  PermissionSnapshot._({
    required this.companyId,
    required this.employeeId,
    required this.isCompanyManager,
    required List<PermissionRole> roles,
    required Set<String> permissions,
    required this.revision,
  }) : roles = List.unmodifiable(roles),
       permissions = Set.unmodifiable(permissions);

  factory PermissionSnapshot.fromJson(Object? raw) {
    if (raw is! Map ||
        (raw.containsKey('isCompanyManager')
                ? raw['isCompanyManager']
                : raw['isCompanyAdmin'])
            is! bool ||
        raw['roles'] is! List ||
        raw['permissions'] is! List) {
      throw const FormatException('Invalid permission snapshot.');
    }
    final companyId = _nonEmpty(raw['companyId']);
    final employeeId = _nonEmpty(raw['employeeId']);
    final revision = _nonEmpty(raw['revision']);
    if (!RegExp(r'^[0-9a-fA-F]{64}$').hasMatch(revision)) {
      throw const FormatException('Invalid permission revision.');
    }
    final roles = <PermissionRole>[];
    final roleIds = <String>{};
    for (final role in raw['roles'] as List) {
      if (role is! Map) throw const FormatException('Invalid role.');
      final id = _nonEmpty(role['id']);
      if (!roleIds.add(id)) throw const FormatException('Duplicate role.');
      roles.add(PermissionRole(id: id, name: _nonEmpty(role['name'])));
    }
    final permissions = <String>{};
    for (final value in raw['permissions'] as List) {
      if (!permissions.add(_nonEmpty(value))) {
        throw const FormatException('Duplicate permission.');
      }
    }
    return PermissionSnapshot._(
      companyId: companyId,
      employeeId: employeeId,
      isCompanyManager:
          (raw.containsKey('isCompanyManager')
                  ? raw['isCompanyManager']
                  : raw['isCompanyAdmin'])
              as bool,
      roles: roles,
      permissions: permissions,
      revision: revision,
    );
  }

  static String _nonEmpty(Object? value) {
    if (value is! String || value.isEmpty || value.trim() != value) {
      throw const FormatException('Invalid permission snapshot field.');
    }
    return value;
  }

  bool belongsTo({required String companyId, required String employeeId}) =>
      this.companyId == companyId && this.employeeId == employeeId;

  // The backend includes effective reserved grants for current company admins.
  // Do not infer permission from admin status or JWT role names.
  bool allows(String permission) => permissions.contains(permission);
}
