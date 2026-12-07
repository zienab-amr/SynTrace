class JiraWritePolicy {
  static const permissions = <String, String>{
    'create': 'Jira.CreateIssues',
    'edit': 'Jira.EditIssues',
    'assign': 'Jira.AssignIssues',
    'comment': 'Jira.AddComments',
    'transition': 'Jira.TransitionIssues',
    'delete': 'Jira.DeleteIssues',
  };

  static bool canPropose(String operation, bool Function(String) allows) {
    final permission = permissions[operation];

    return permission != null &&
        allows('Assistant.Use') &&
        allows('Projects.Read') &&
        allows('Jira.Read') &&
        allows(permission) &&
        (operation == 'create' || allows('Tasks.Read'));
  }

  static bool canOpen(bool Function(String) allows) =>
      permissions.keys.any((op) => canPropose(op, allows));

  static bool canProposePlan(
    List<JiraWriteTarget> actions,
    bool Function(String) allows,
  ) =>
      actions.isNotEmpty &&
      actions.length <= 20 &&
      (actions.length == 1 || allows('Jira.BulkOperations')) &&
      actions.every((action) => canPropose(action.operation, allows));
}

class JiraWriteTarget {
  JiraWriteTarget({required this.operation, this.issueKey}) {
    if (!JiraWritePolicy.permissions.containsKey(operation)) {
      throw const FormatException('Unsupported Jira operation.');
    }

    if (operation == 'create') {
      if (issueKey != null) {
        throw const FormatException(
          'Create must not specify an existing issue.',
        );
      }
    } else if (issueKey == null ||
        issueKey!.length > 64 ||
        !RegExp(r'^[A-Z][A-Z0-9_]*-[1-9][0-9]*$').hasMatch(issueKey!)) {
      throw const FormatException('An exact issue key is required.');
    }
  }

  final String operation;
  final String? issueKey;

  Map<String, dynamic> toJson() => {
    'operation': operation,
    if (issueKey != null) 'issueKey': issueKey,
  };
}

class JiraWriteRequest {
  JiraWriteRequest({
    required this.projectId,
    required String instruction,
    required List<JiraWriteTarget> actions,
  }) : instruction = instruction.trim(),
       actions = List.unmodifiable(actions) {
    if (projectId.trim().isEmpty ||
        projectId.length > 450 ||
        this.instruction.isEmpty ||
        this.instruction.length > 2000 ||
        actions.isEmpty ||
        actions.length > 20) {
      throw const FormatException('Invalid Jira preview request.');
    }
  }

  final String projectId;
  final String instruction;
  final List<JiraWriteTarget> actions;

  Map<String, dynamic> authorizationJson() => {
    'projectId': projectId,
    'actions': actions.map((action) => action.toJson()).toList(),
  };

  Map<String, dynamic> toJson() => {
    ...authorizationJson(),
    'instruction': instruction,
  };
}
