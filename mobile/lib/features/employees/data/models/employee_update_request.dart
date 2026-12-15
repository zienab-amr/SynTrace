class EmployeeUpdateRequest {
  EmployeeUpdateRequest({
    required String employeeId,
    required String firstName,
    required String lastName,
    required String phoneNumber,
  }) : employeeId = employeeId.trim(),
       firstName = firstName.trim(),
       lastName = lastName.trim(),
       phoneNumber = phoneNumber.trim() {
    if (this.employeeId.isEmpty ||
        this.employeeId.length > 100 ||
        this.firstName.isEmpty ||
        this.firstName.length > 100 ||
        this.lastName.isEmpty ||
        this.lastName.length > 100 ||
        this.phoneNumber.length > 40) {
      throw const FormatException('Invalid employee details.');
    }
  }
  final String employeeId;
  final String firstName;
  final String lastName;
  final String phoneNumber;
  Map<String, Object?> toJson() => {
    'employeeId': employeeId,
    'firstName': firstName,
    'lastName': lastName,
    'phoneNumber': phoneNumber.isEmpty ? null : phoneNumber,
  };
}
