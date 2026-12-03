import 'package:equatable/equatable.dart';

import 'package:syntrace/features/projects/data/models/project_api_model.dart';

class DashboardCounts extends Equatable {
  final int? clients, activeClients, knowledge;
  final bool knowledgeLimited, clientsUnavailable, knowledgeUnavailable;
  const DashboardCounts({
    this.clients,
    this.activeClients,
    this.knowledge,
    this.knowledgeLimited = false,
    this.clientsUnavailable = false,
    this.knowledgeUnavailable = false,
  });
  bool get hasError => clientsUnavailable || knowledgeUnavailable;
  @override
  List<Object?> get props => [
    clients,
    activeClients,
    knowledge,
    knowledgeLimited,
    clientsUnavailable,
    knowledgeUnavailable,
  ];
}

class DashboardData extends Equatable {
  final DashboardCounts counts;
  final List<ProjectApiModel>? projects;
  final int? teamMembersCount;

  final String? projectsError;
  final String? teamError;

  const DashboardData({
    this.counts = const DashboardCounts(),
    this.projects,
    this.teamMembersCount,
    this.projectsError,
    this.teamError,
  });

  int? get totalProjects => projects?.length;

  int? get activeProjects {
    final items = projects;

    if (items == null) return null;

    if (items.any(
      (project) =>
          project.status == null || project.status == ProjectApiStatus.unknown,
    )) {
      return null;
    }

    return items
        .where((project) => project.status == ProjectApiStatus.inProgress)
        .length;
  }

  int? get completedProjects {
    final items = projects;

    if (items == null) return null;

    if (items.any(
      (project) =>
          project.status == null || project.status == ProjectApiStatus.unknown,
    )) {
      return null;
    }

    return items
        .where((project) => project.status == ProjectApiStatus.completed)
        .length;
  }

  List<ProjectApiModel> get previewProjects =>
      List.unmodifiable(projects?.take(3) ?? const <ProjectApiModel>[]);

  bool get hasProjectsError => projectsError != null;

  bool get hasTeamError => teamError != null;

  @override
  List<Object?> get props => [
    counts,
    projects,
    teamMembersCount,
    projectsError,
    teamError,
  ];
}
