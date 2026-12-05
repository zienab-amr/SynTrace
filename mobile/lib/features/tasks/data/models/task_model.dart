class TaskModel {
  final String id;
  final String projectId;
  final String title;
  final String status;
  final String priority;
  final String assigneeName;
  final String? key, description, issueType, dueDate, jiraUrl;
  final List<String>? sprintIds;
  final List<String> projectNames;
  final String? assigneeAccountId;

  const TaskModel({
    required this.id,
    required this.projectId,
    required this.title,
    required this.status,
    required this.priority,
    required this.assigneeName,
    this.key,
    this.description,
    this.issueType,
    this.dueDate,
    this.jiraUrl,
    this.sprintIds,
    this.projectNames = const [],
    this.assigneeAccountId,
  });

  factory TaskModel.fromJson(Map json) {
    final projects = (json['projects'] as List).cast<Map>();
    final assignee = json['assignee'] as Map?;
    return TaskModel(
      id: json['id'] as String,
      key: json['key'] as String,
      projectId: projects.isEmpty ? '' : projects.first['id'] as String,
      projectNames: List.unmodifiable(projects.map((p) => p['name'] as String)),
      title: json['summary'] as String? ?? 'Summary unavailable',
      status: json['status'] as String? ?? '',
      priority: json['priority'] as String? ?? '',
      assigneeName: assignee == null
          ? 'Unassigned'
          : assignee['displayName'] as String? ?? 'Name unavailable',
      assigneeAccountId: assignee?['accountId'] as String?,
      description: json['description'] as String?,
      issueType: json['issueType'] as String?,
      dueDate: json['dueDate'] as String?,
      jiraUrl: json['jiraUrl'] as String?,
      sprintIds: (json['sprintIds'] as List?)?.cast<String>(),
    );
  }
}

class TaskPage {
  const TaskPage(
    this.items,
    this.totalCount,
    this.nextOffset,
    this.syncStatus,
    this.lastSyncedAt,
  );
  final List<TaskModel> items;
  final int totalCount;
  final int? nextOffset;
  final String syncStatus;
  final DateTime? lastSyncedAt;

  factory TaskPage.fromJson(Map json) => TaskPage(
    List.unmodifiable(
      (json['items'] as List).map((e) => TaskModel.fromJson(e as Map)),
    ),
    json['totalCount'] as int,
    json['nextOffset'] as int?,
    json['syncStatus'] as String,
    DateTime.tryParse(json['lastSyncedAt'] as String? ?? ''),
  );
}
