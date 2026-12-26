bool isReservedRoleName(String name) => const {
  'MANAGER',
  'ADMIN',
  'PLATFORM ADMIN',
  'PLATFORMADMIN',
  'PLATFORM_ADMIN',
  'PLATFORM-ADMIN',
  'PLATFORM OPERATOR',
  'PLATFORMOPERATOR',
  'PLATFORM_OPERATOR',
}.contains(name.trim().toUpperCase());
