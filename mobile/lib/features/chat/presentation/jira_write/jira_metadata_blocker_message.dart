String jiraMetadataBlockerMessage(Map<String, dynamic> blocker) {
  final code = blocker['code'];
  final field = blocker['field'];

  if (code == 'createFieldNotSettable' && field == 'labels') {
    return 'Jira does not allow the required system correlation '
        'label. Issue creation cannot be confirmed until '
        'the Jira field configuration permits labels.';
  }

  return switch (code) {
    'deleteSubtasksUnverified' =>
      'Unable to verify whether this issue has subtasks.',
    'deleteHasSubtasks' =>
      'This issue has subtasks. Automatic subtask deletion is disabled.',
    'conflictingDeleteTarget' =>
      'Another operation conflicts with the proposed deletion.',
    'missingRequiredField' => 'A required Jira field is missing.',
    'createFieldNotSettable' => 'The required Jira field cannot be set.',
    'fieldNotEditable' => 'The selected Jira field cannot be edited.',
    'issueTypeSelectionRequired' => 'Select a Jira issue type.',
    'subtaskTypeSelectionRequired' => 'Select a Jira subtask type.',
    'assigneeSelectionRequired' =>
      'Select an assignable Jira account explicitly.',
    'assigneeNotCurrentlyAssignable' =>
      'The selected Jira account is not currently assignable.',
    'transitionSelectionRequired' => 'Select the required Jira transition.',
    'transitionRequiredField' =>
      'The Jira transition requires additional fields.',
    _ => code?.toString() ?? 'Jira metadata requires attention.',
  };
}
