import 'package:flutter/foundation.dart';

class EmployeeRoleSet {
  final String employeeId;
  final Map<String, String> roles;
  final String revision;

  EmployeeRoleSet._(this.employeeId, Map<String, String> roles, this.revision)
    : roles = Map.unmodifiable(roles);

  factory EmployeeRoleSet.fromJson(dynamic raw, {required String employeeId}) {
    if (raw is! Map ||
        raw['employeeId'] != employeeId ||
        raw['roles'] is! List ||
        raw['revision'] is! String ||
        !RegExp(r'^[a-fA-F0-9]{64}$').hasMatch(raw['revision'] as String)) {
      throw const FormatException('Invalid employee role-set response.');
    }
    final roles = <String, String>{};
    for (final item in raw['roles'] as List) {
      if (item is! Map || item['id'] is! String || item['name'] is! String) {
        throw const FormatException('Invalid role response.');
      }
      final id = item['id'] as String;
      final name = item['name'] as String;
      if (id.isEmpty ||
          id.trim() != id ||
          id.length > 450 ||
          name.trim().isEmpty ||
          roles.containsKey(id)) {
        throw const FormatException('Invalid or duplicate role.');
      }
      roles[id] = name;
    }
    return EmployeeRoleSet._(employeeId, roles, raw['revision'] as String);
  }

  bool differsFrom(Set<String> ids) => !setEquals(roles.keys.toSet(), ids);

  Map<String, dynamic> replacementBody(Set<String> ids) {
    if (ids.length > 500 ||
        ids.any((id) => id.isEmpty || id.trim() != id || id.length > 450)) {
      throw const FormatException('Invalid role selection.');
    }
    return {'roleIds': ids.toList()..sort(), 'revision': revision};
  }
}
