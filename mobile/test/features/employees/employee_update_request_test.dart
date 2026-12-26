import 'package:flutter_test/flutter_test.dart';
import 'package:syntrace/features/employees/data/models/employee_update_request.dart';

void main() {
  test('update sends only allowed fields and normalizes whitespace', () {
    final request = EmployeeUpdateRequest(
      employeeId: 'member',
      firstName: ' Alice ',
      lastName: ' Smith ',
      phoneNumber: ' +201234567890 ',
    );
    expect(request.toJson(), {
      'employeeId': 'member',
      'firstName': 'Alice',
      'lastName': 'Smith',
      'phoneNumber': '+201234567890',
    });
    expect(request.toJson().containsKey('email'), isFalse);
    expect(request.toJson().containsKey('roleIds'), isFalse);
  });
  test('empty optional phone uses null', () {
    expect(
      EmployeeUpdateRequest(
        employeeId: 'member',
        firstName: 'A',
        lastName: 'B',
        phoneNumber: ' ',
      ).toJson()['phoneNumber'],
      isNull,
    );
  });
  test('invalid required fields are rejected', () {
    expect(
      () => EmployeeUpdateRequest(
        employeeId: 'member',
        firstName: ' ',
        lastName: 'B',
        phoneNumber: '',
      ),
      throwsFormatException,
    );
  });
}
