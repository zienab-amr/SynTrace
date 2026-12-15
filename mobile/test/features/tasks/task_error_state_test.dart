import 'package:flutter_test/flutter_test.dart';
import 'package:syntrace/features/tasks/presentation/cubit/tasks_state.dart';

void main() {
  const message = 'No synchronized Jira project is mapped.';
  test('Missing mapping is only classified for a client response', () {
    expect(const TasksError(message, status: 404).isMissingJiraMapping, isTrue);
    for (final status in [401, 403, 500, null]) {
      expect(TasksError(message, status: status).isMissingJiraMapping, isFalse);
    }
  });
  test('Problem metadata is retained in state equality', () {
    expect(
      const TasksError('Failure', status: 404, code: 'a'),
      isNot(const TasksError('Failure', status: 500, code: 'b')),
    );
  });
}
