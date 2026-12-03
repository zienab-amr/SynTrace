String _requiredString(Object? value) {
  if (value is! String || value.isEmpty || value.trim() != value) {
    throw const FormatException('Invalid permission contract field.');
  }
  return value;
}

class RolePermissionDefinition {
  final String key;
  final String label;
  final String? description;
  final bool requiresCompanyAdmin;
  final bool assignable;

  const RolePermissionDefinition._(
    this.key,
    this.label,
    this.description,
    this.requiresCompanyAdmin,
    this.assignable,
  );

  factory RolePermissionDefinition.fromJson(Object? raw) {
    if (raw is! Map ||
        raw['requiresCompanyAdmin'] is! bool ||
        raw['assignable'] is! bool) {
      throw const FormatException('Invalid permission definition.');
    }
    final admin = raw['requiresCompanyAdmin'] as bool;
    final assignable = raw['assignable'] as bool;
    if (admin && assignable) {
      throw const FormatException('Reserved permission is assignable.');
    }
    return RolePermissionDefinition._(
      _requiredString(raw['key']),
      _requiredString(raw['label']),
      raw['description'] == null ? null : _requiredString(raw['description']),
      admin,
      assignable,
    );
  }
}

class RolePermissionModule {
  final String name;
  final List<RolePermissionDefinition> permissions;
  RolePermissionModule._(this.name, List<RolePermissionDefinition> permissions)
    : permissions = List.unmodifiable(permissions);

  Set<String> get assignableKeys => {
    for (final permission in permissions)
      if (permission.assignable) permission.key,
  };
}

class RolePermissionCatalog {
  final List<RolePermissionModule> modules;
  RolePermissionCatalog._(List<RolePermissionModule> modules)
    : modules = List.unmodifiable(modules);

  factory RolePermissionCatalog.fromJson(Object? raw) {
    if (raw is! Map || raw['modules'] is! List) {
      throw const FormatException('Invalid permission catalog.');
    }
    final modules = <RolePermissionModule>[];
    final moduleNames = <String>{};
    final keys = <String>{};
    for (final item in raw['modules'] as List) {
      if (item is! Map || item['permissions'] is! List) {
        throw const FormatException('Invalid module.');
      }
      final name = _requiredString(item['module']);
      if (!moduleNames.add(name)) {
        throw const FormatException('Duplicate module.');
      }
      final definitions = <RolePermissionDefinition>[];
      for (final value in item['permissions'] as List) {
        final definition = RolePermissionDefinition.fromJson(value);
        if (!keys.add(definition.key)) {
          throw const FormatException('Duplicate permission.');
        }
        definitions.add(definition);
      }
      modules.add(RolePermissionModule._(name, definitions));
    }
    if (modules.isEmpty) {
      throw const FormatException('Empty permission catalog.');
    }
    return RolePermissionCatalog._(modules);
  }
}

class RolePermissionSnapshot {
  final String roleId;
  final String? roleName;
  final Set<String> permissions;
  final String revision;

  RolePermissionSnapshot._(
    this.roleId,
    this.roleName,
    Set<String> permissions,
    this.revision,
  ) : permissions = Set.unmodifiable(permissions);

  factory RolePermissionSnapshot.fromJson(
    Object? raw, {
    required String roleId,
  }) {
    if (raw is! Map ||
        raw['roleId'] != roleId ||
        raw['permissions'] is! List ||
        (raw['roleName'] != null && raw['roleName'] is! String)) {
      throw const FormatException('Invalid role permission snapshot.');
    }
    final revision = _requiredString(raw['revision']);
    if (!RegExp(r'^[0-9a-fA-F]{64}$').hasMatch(revision)) {
      throw const FormatException('Invalid role revision.');
    }
    final grants = <String>{};
    for (final value in raw['permissions'] as List) {
      if (!grants.add(_requiredString(value))) {
        throw const FormatException('Duplicate role grant.');
      }
    }
    return RolePermissionSnapshot._(
      roleId,
      raw['roleName'] as String?,
      grants,
      revision,
    );
  }

  Map<String, Object> moduleReplacement(
    RolePermissionModule module,
    Set<String> selected,
  ) {
    if (!module.assignableKeys.containsAll(selected)) {
      throw const FormatException('Reserved or out-of-module permission.');
    }
    return {
      'mode': 'Module',
      'module': module.name,
      'permissions': selected.toList()..sort(),
      'revision': revision,
    };
  }
}
