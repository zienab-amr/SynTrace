import 'package:syntrace/features/chat/data/jira_write/jira_write_request.dart';
import 'package:syntrace/features/traceability/data/traceability_repository.dart';
import 'package:syntrace/features/meetings/data/repositories/meeting_contract_repository.dart';
import 'package:syntrace/core/router/routes.dart';
import 'assistant_permission_policy.dart';
import 'project_permission_policy.dart';

/// Feature-level UI rules. The API still enforces resource and tenant scope.
/// Mixed-feature pages (Dashboard, Settings, Graph) need separate data gates.
class PermissionRoutePolicy {
  PermissionRoutePolicy._();

  static List<String> requiredAny(String path) {
    if (path == AppRoutes.graph) return const ['KnowledgeGraph.Read'];
    if (path == AppRoutes.notifications) return const ['Notifications.Read'];
    if (path == AppRoutes.audit) return const ['Audit.Read'];
    if (path == AppRoutes.createProject) return const ['Projects.Create'];
    if (path == '/projects/clients') return const ['Clients.Read'];
    if (path == AppRoutes.projects ||
        path.startsWith('${AppRoutes.projects}/')) {
      return const ['Projects.Read'];
    }
    if (path == AppRoutes.employees ||
        path == AppRoutes.developers ||
        path.startsWith('${AppRoutes.profile}/')) {
      return const ['Employees.Read'];
    }
    if (path == AppRoutes.roles) return const ['Roles.Read'];
    if (path == AppRoutes.chat) {
      return const ['Assistant.Use', 'Assistant.ReadHistory'];
    }
    if (path == AppRoutes.meetings) {
      return const [
        'Meetings.ReadApproved',
        'Meetings.ReadPending',
        'Meetings.Create',
        'Meetings.UseAgent',
      ];
    }
    if (path == AppRoutes.tasks || path == AppRoutes.jiraActivity) {
      return const ['Jira.Read'];
    }
    return const [];
  }

  static bool canOpen(String path, bool Function(String) allows) {
    if (path.startsWith('/projects/') && path.endsWith('/live-meetings')) {
      return allows('Projects.Read') &&
          (allows('Meetings.ManageLiveSessions') ||
              allows('Meetings.ReadPending') ||
              allows('Meetings.ReadApproved'));
    }
    if (path == AppRoutes.traceability ||
        path.startsWith('${AppRoutes.traceability}/')) {
      return TraceabilityRepository.canRead(allows);
    }
    if (path == AppRoutes.jiraWrite) {
      return JiraWritePolicy.canOpen(allows);
    }
    if (path == AppRoutes.liveMeetings) {
      return allows('Projects.Read') && allows('Meetings.ManageLiveSessions');
    }
    if (path == AppRoutes.meetingAi) {
      return MeetingContractRepository.enabled &&
          (allows('Meetings.UseAgent') ||
              allows('Meetings.ReadApproved') ||
              allows('Meetings.ReadPending') ||
              allows('Meetings.Create'));
    }
    if (path == AppRoutes.graph) {
      return allows('Projects.Read') && allows('KnowledgeGraph.Read');
    }
    if (path == AppRoutes.knowledgeLibrary) {
      return allows('Clients.Read') &&
          (allows('Documentation.ReadPending') ||
              allows('Documentation.ReadApproved') ||
              allows('Requirements.ReadPending') ||
              allows('Requirements.ReadApproved'));
    }
    if (path == AppRoutes.chat) {
      return AssistantPermissionPolicy.canOpen(allows);
    }
    if (path == AppRoutes.createProject) {
      return ProjectPermissionPolicy.canCreateProject(allows);
    }
    if (path == AppRoutes.tasks) {
      return allows('Projects.Read') &&
          allows('Jira.Read') &&
          (allows('Tasks.Read') || allows('Tasks.ReadOwn'));
    }
    final required = requiredAny(path);
    return required.isEmpty || required.any(allows);
  }
}
