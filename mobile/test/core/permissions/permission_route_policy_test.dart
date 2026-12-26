import 'package:flutter_test/flutter_test.dart';
import 'package:syntrace/core/permissions/permission_route_policy.dart';
import 'package:syntrace/core/router/routes.dart';
import 'package:syntrace/features/meetings/data/repositories/meeting_contract_repository.dart';

void main() {
  bool open(String path, Set<String> grants) =>
      PermissionRoutePolicy.canOpen(path, grants.contains);
  test('project directory and direct project links require read access', () {
    expect(open(AppRoutes.projects, {}), isFalse);
    expect(open('/projects/abc', {'Projects.Read'}), isTrue);
    expect(open('/projects/abc', {'Clients.Read'}), isFalse);
  });
  test(
    'specific client and create routes are not treated as project details',
    () {
      expect(open('/projects/clients', {'Projects.Read'}), isFalse);
      expect(open('/projects/clients', {'Clients.Read'}), isTrue);
      expect(open(AppRoutes.createProject, {'Projects.Read'}), isFalse);
      expect(open(AppRoutes.createProject, {'Projects.Create'}), isFalse);
      expect(
        open(AppRoutes.createProject, {'Projects.Create', 'Clients.Read'}),
        isTrue,
      );
    },
  );
  test('meeting summary returns only to an authorized project room list', () {
    final path = AppRoutes.projectLiveMeetings('abc');
    expect(open(path, {'Projects.Read'}), isFalse);
    expect(open(path, {'Meetings.ManageLiveSessions'}), isFalse);
    expect(open(path, {'Projects.Read', 'Meetings.ReadApproved'}), isTrue);
    expect(
      open(path, {'Projects.Read', 'Meetings.ManageLiveSessions'}),
      isTrue,
    );
  });
  test('employee paths and legacy developer alias use employee read', () {
    for (final path in [
      AppRoutes.employees,
      AppRoutes.developers,
      '/profile/abc',
    ]) {
      expect(open(path, {}), isFalse);
      expect(open(path, {'Employees.Read'}), isTrue);
    }
  });
  test('role screen requires an explicit server grant', () {
    expect(open(AppRoutes.roles, {'Employees.Read'}), isFalse);
    expect(open(AppRoutes.roles, {'Roles.Read'}), isTrue);
  });
  test('assistant and meeting entry points accept applicable grants', () {
    expect(open(AppRoutes.chat, {}), isFalse);
    expect(open(AppRoutes.chat, {'Assistant.ReadHistory'}), isTrue);
    expect(open(AppRoutes.chat, {'Assistant.Use'}), isFalse);
    expect(open(AppRoutes.chat, {'Assistant.Use', 'Projects.Read'}), isTrue);
    expect(open(AppRoutes.meetings, {'Meetings.ReadApproved'}), isTrue);
    expect(open(AppRoutes.meetings, {'Meetings.Create'}), isTrue);
    expect(open(AppRoutes.meetings, {'Projects.Read'}), isFalse);
  });
  test(
    'Jira routes require Jira read while recovery routes remain accessible',
    () {
      expect(open(AppRoutes.tasks, {}), isFalse);
      expect(open(AppRoutes.jiraActivity, {'Jira.Read'}), isTrue);
      expect(open(AppRoutes.workspace, {}), isTrue);
      expect(open(AppRoutes.settings, {}), isTrue);
      expect(open(AppRoutes.jiraCallback, {}), isTrue);
    },
  );
  test(
    'separate workspace tool routes retain existing permission boundaries',
    () {
      final trace = {
        'Projects.Read',
        'KnowledgeGraph.Read',
        'Requirements.ReadApproved',
      };
      for (final path in [
        AppRoutes.traceability,
        '${AppRoutes.traceability}/project',
      ]) {
        expect(open(path, trace), isTrue);
        for (final grant in trace) {
          expect(open(path, {...trace}..remove(grant)), isFalse);
        }
      }
      final write = {
        'Assistant.Use',
        'Projects.Read',
        'Jira.Read',
        'Jira.CreateIssues',
      };
      expect(open(AppRoutes.jiraWrite, write), isTrue);
      for (final grant in write) {
        expect(open(AppRoutes.jiraWrite, {...write}..remove(grant)), isFalse);
      }
      expect(open(AppRoutes.liveMeetings, {'Projects.Read'}), isFalse);
      expect(
        open(AppRoutes.liveMeetings, {'Meetings.ManageLiveSessions'}),
        isFalse,
      );
      expect(
        open(AppRoutes.liveMeetings, {
          'Projects.Read',
          'Meetings.ManageLiveSessions',
        }),
        isTrue,
      );
      expect(open(AppRoutes.meetingAi, {}), isFalse);
      expect(
        open(AppRoutes.meetingAi, {'Meetings.UseAgent'}),
        MeetingContractRepository.enabled,
      );
    },
  );
}
