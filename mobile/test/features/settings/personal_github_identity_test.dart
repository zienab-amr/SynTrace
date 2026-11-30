import 'package:flutter_test/flutter_test.dart';
import 'package:syntrace/features/settings/data/models/github_model.dart';

void main() {
  GitHubEmployeeStatus parse(Map<String, dynamic> json) =>
      GitHubEmployeeStatus.fromIdentityResponse(json, employeeId: 'employee-a');

  test('company connection is not a personal GitHub connection', () {
    final status = parse({
      'employeeId': 'employee-a',
      'github': null,
      'jira': {'accountId': 'jira-a'},
      'linkedTogether': false,
      'connected': true,
    });
    expect(status.connected, isFalse);
    expect(status.githubUserId, isNull);
  });

  test('personal GitHub identity is read independently from Jira', () {
    final status = parse({
      'employeeId': 'employee-a',
      'github': {'userId': 123, 'login': 'developer'},
      'jira': null,
      'linkedTogether': false,
      'jiraIdentityAmbiguous': true,
    });
    expect(status.connected, isTrue);
    expect(status.githubUserId, 123);
    expect(status.githubLogin, 'developer');
  });

  test('verified GitHub ID is enough when login is not available', () {
    final status = parse({
      'employeeId': 'employee-a',
      'github': {'userId': 123, 'login': null},
    });
    expect(status.connected, isTrue);
    expect(status.githubLogin, isNull);
  });

  test('rejects identity belonging to a different employee', () {
    expect(
      () => parse({'employeeId': 'employee-b', 'github': null}),
      throwsFormatException,
    );
  });

  test('missing GitHub field is not treated as disconnected', () {
    expect(() => parse({'employeeId': 'employee-a'}), throwsFormatException);
  });

  test('invalid linked GitHub account fails closed', () {
    for (final identity in [
      {'userId': 0, 'login': 'developer'},
      {'userId': 123, 'login': 456},
      {'userId': '123', 'login': 'developer'},
    ]) {
      expect(
        () => parse({'employeeId': 'employee-a', 'github': identity}),
        throwsFormatException,
      );
    }
  });
}
