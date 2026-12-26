import 'package:flutter_test/flutter_test.dart';
import 'package:syntrace/features/chat/data/jira_write/jira_write_request.dart';

void main() {
  final grants = {
    'Assistant.Use',
    'Projects.Read',
    'Jira.Read',
    'Jira.CreateIssues',
    'Jira.EditIssues',
    'Tasks.Read',
  };

  test('Create is allowed with the required grants', () {
    expect(JiraWritePolicy.canPropose('create', grants.contains), isTrue);
  });

  test('Unknown operations fail closed', () {
    expect(JiraWritePolicy.canPropose('execute', grants.contains), isFalse);
  });

  test('Existing issue operations require Tasks.Read', () {
    final restricted = {...grants}..remove('Tasks.Read');

    expect(JiraWritePolicy.canPropose('edit', restricted.contains), isFalse);
  });

  test('Multiple independent actions require bulk permission', () {
    final actions = [
      JiraWriteTarget(operation: 'create'),
      JiraWriteTarget(operation: 'create'),
    ];

    expect(JiraWritePolicy.canProposePlan(actions, grants.contains), isFalse);

    expect(
      JiraWritePolicy.canProposePlan(
        actions,
        {...grants, 'Jira.BulkOperations'}.contains,
      ),
      isTrue,
    );
  });

  test('Create omits existing issue key', () {
    expect(JiraWriteTarget(operation: 'create').toJson(), {
      'operation': 'create',
    });
  });

  test('Invalid issue targets are rejected', () {
    expect(
      () => JiraWriteTarget(operation: 'delete', issueKey: 'invalid'),
      throwsFormatException,
    );
  });

  test('Instruction length is bounded', () {
    expect(
      () => JiraWriteRequest(
        projectId: 'project',
        instruction: List.filled(2001, 'a').join(),
        actions: [JiraWriteTarget(operation: 'create')],
      ),
      throwsFormatException,
    );
  });

  test('Preflight excludes the instruction', () {
    final request = JiraWriteRequest(
      projectId: 'project',
      instruction: 'Prepare an issue',
      actions: [JiraWriteTarget(operation: 'create')],
    );

    expect(request.authorizationJson().containsKey('instruction'), isFalse);

    expect(request.toJson()['instruction'], 'Prepare an issue');
  });
}
