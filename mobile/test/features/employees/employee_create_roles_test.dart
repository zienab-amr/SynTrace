import 'package:flutter_test/flutter_test.dart';
import 'package:syntrace/features/employees/data/models/employee_create_roles.dart';

void main() {
  test('creates deterministic multi-role payload', () {
    expect(EmployeeCreateRoles.validate({'b', 'a'}), ['a', 'b']);
  });
  test('invalid role IDs fail closed', () {
    expect(EmployeeCreateRoles.validate({}), isNull);
    expect(EmployeeCreateRoles.validate({' a'}), isNull);
    expect(EmployeeCreateRoles.validate({' '}), isNull);
    expect(
      EmployeeCreateRoles.validate({for (var i = 0; i < 501; i++) '$i'}),
      isNull,
    );
  });
}
