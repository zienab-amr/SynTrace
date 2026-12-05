import 'package:flutter_test/flutter_test.dart';
import 'package:syntrace/core/permissions/permission_route_policy.dart';
import 'package:syntrace/core/router/routes.dart';
import 'package:syntrace/features/tasks/data/models/task_model.dart';
import 'package:syntrace/features/tasks/data/repositories/tasks_repository.dart';

void main() {
  test('list read routes use server scopes and encoded project IDs', () {
    expect(TasksRepository.listPath(TaskScope.all), '/tasks');
    expect(TasksRepository.listPath(TaskScope.mine), '/tasks/me');
    expect(TasksRepository.listPath(TaskScope.bugs), '/bugs');
    expect(
      TasksRepository.listPath(TaskScope.all, projectId: 'p/1'),
      '/projects/p%2F1/jira/issues',
    );
    expect(
      TasksRepository.listPath(TaskScope.bugs, projectId: 'p1'),
      '/projects/p1/jira/bugs',
    );
    expect(
      () => TasksRepository.listPath(TaskScope.mine, projectId: 'p1'),
      throwsArgumentError,
    );
  });
  test('own tasks permission does not grant organization-wide reads', () {
    final grants = {'Projects.Read', 'Jira.Read', 'Tasks.ReadOwn'};
    expect(TasksRepository.canRead(grants.contains, TaskScope.mine), isTrue);
    expect(TasksRepository.canRead(grants.contains, TaskScope.all), isFalse);
    expect(TasksRepository.canRead(grants.contains, TaskScope.bugs), isFalse);
    expect(
      PermissionRoutePolicy.canOpen(AppRoutes.tasks, grants.contains),
      isTrue,
    );
    expect(
      PermissionRoutePolicy.canOpen(AppRoutes.tasks, {'Jira.Read'}.contains),
      isFalse,
    );
    grants.remove('Jira.Read');
    expect(TasksRepository.canRead(grants.contains, TaskScope.mine), isFalse);
  });
  test('page preserves missing values and exact Jira statuses', () {
    final page = TaskPage.fromJson({
      'items': [
        {
          'id': 'db1',
          'key': 'SYN-42',
          'summary': 'Fix',
          'projects': [],
          'status': 'Waiting for QA',
          'priority': null,
          'assignee': {'accountId': 'a1', 'displayName': null},
          'sprintIds': null,
        },
      ],
      'totalCount': 31,
      'nextOffset': 30,
      'syncStatus': 'Syncing',
      'lastSyncedAt': null,
    });
    expect(page.totalCount, 31);
    expect(page.nextOffset, 30);
    expect(page.lastSyncedAt, isNull);
    expect(page.items.single.status, 'Waiting for QA');
    expect(page.items.single.priority, isEmpty);
    expect(page.items.single.sprintIds, isNull);
    expect(page.items.single.assigneeName, 'Name unavailable');
    expect(page.items.single.assigneeAccountId, 'a1');
  });
}
