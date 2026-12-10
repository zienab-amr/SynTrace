class EmployeeCreateRoles {
  EmployeeCreateRoles._();

  /// The server accepts 1–500 distinct, nonblank IDs, each at most 450 chars.
  static List<String>? validate(Set<String> roleIds) {
    if (roleIds.isEmpty ||
        roleIds.length > 500 ||
        roleIds.any(
          (id) => id.trim().isEmpty || id != id.trim() || id.length > 450,
        )) {
      return null;
    }
    return roleIds.toList()..sort();
  }
}
