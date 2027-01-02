import 'package:go_router/go_router.dart';
import 'package:syntrace/core/permissions/permission_route_policy.dart';
import 'package:syntrace/core/router/routes.dart';
import 'package:syntrace/features/graph/presentation/screens/workspace_graph_screen.dart';
import '../widgets/details/project_details_layout.dart';
import 'package:syntrace/features/live_meetings/presentation/screens/project_live_meetings_screen.dart';
import 'package:syntrace/core/permissions/permission_runtime.dart';
import 'package:syntrace/core/permissions/permission_detail_boundary.dart';
import 'package:material_ui/material_ui.dart';
import 'package:syntrace/features/traceability/data/traceability_repository.dart';
import 'package:syntrace/features/traceability/presentation/traceability_screen.dart';

import '../widgets/knowledge/project_knowledge_section.dart';

import 'package:flutter_bloc/flutter_bloc.dart';

import 'package:syntrace/core/models/user_model.dart';
import 'package:syntrace/core/services/current_user_service.dart';
import 'package:syntrace/shared/widgets/layouts/app_page_scaffold.dart';

import '../../data/models/project_api_model.dart';
import '../../data/models/github_activity_model.dart';

import '../cubit/details/project_details_cubit.dart';
import '../cubit/details/project_details_state.dart';

import '../widgets/details/project_details_tabs.dart';
import '../widgets/details/project_cache_indicator.dart';
import '../widgets/details/members/project_members_section.dart';

import '../widgets/details/overview/project_overview.dart';
import '../widgets/details/overview/project_edit_dialog.dart';
import '../widgets/details/overview/project_unavailable_tab.dart';
import '../widgets/details/overview/project_details_error.dart';

import '../widgets/details/project_team_notes_section.dart';
import '../widgets/overlays/project_overlays.dart';
import '../widgets/details/project_section_switcher.dart';

import '../widgets/github/project_github_integration_section.dart';
import '../widgets/github/activity/github_activity_section.dart';

class ProjectDetailsScreen extends StatelessWidget {
  final String projectId;

  const ProjectDetailsScreen({super.key, required this.projectId});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<UserModel?>(
      valueListenable: CurrentUserService.instance.userNotifier,
      builder: (context, user, _) {
        if (user == null ||
            user.id.isEmpty ||
            user.tenantId?.isNotEmpty != true) {
          return const AppPageScaffold(
            title: 'Project',
            showBackButton: true,
            child: Center(child: Text('Your session is unavailable.')),
          );
        }

        return BlocProvider(
          key: ValueKey(
            '${user.tenantId}-${user.id}-'
            '${user.role}-$projectId',
          ),
          create: (_) =>
              ProjectDetailsCubit(projectId: projectId)..loadProject(),
          child: const _ProjectDetailsView(),
        );
      },
    );
  }
}

class _ProjectDetailsView extends StatefulWidget {
  const _ProjectDetailsView();

  @override
  State<_ProjectDetailsView> createState() => _ProjectDetailsViewState();
}

class _ProjectDetailsViewState extends State<_ProjectDetailsView>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  late final TabController _tabController;

  @override
  void initState() {
    super.initState();

    _tabController = TabController(length: 4, vsync: this);

    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && mounted) {
      context.read<ProjectDetailsCubit>().refresh();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);

    _tabController.dispose();

    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<ProjectDetailsCubit, ProjectDetailsState>(
      builder: (context, state) {
        final cubit = context.read<ProjectDetailsCubit>();

        final project = state.project;

        if (state.isLoading && project == null) {
          return const AppPageScaffold(
            title: 'Project',
            showBackButton: true,
            child: Center(child: CircularProgressIndicator()),
          );
        }

        if (project == null) {
          return AppPageScaffold(
            title: 'Project',
            showBackButton: true,
            child: ProjectDetailsError(
              message: state.errorMessage,
              onRetry: cubit.refresh,
            ),
          );
        }

        return ProjectDetailsLayout(
          title: project.name,
          actions: [
            if (PermissionRuntime.instance.cubit.allows('Projects.Read') &&
                (PermissionRuntime.instance.cubit.allows(
                      'Meetings.ReadApproved',
                    ) ||
                    PermissionRuntime.instance.cubit.allows(
                      'Meetings.ReadPending',
                    ) ||
                    PermissionRuntime.instance.cubit.allows(
                      'Meetings.ManageLiveSessions',
                    )))
              IconButton(
                tooltip: 'Live meetings',
                icon: const Icon(Icons.video_call_outlined),
                onPressed: () =>
                    Navigator.of(context, rootNavigator: true).push(
                      MaterialPageRoute<void>(
                        builder: (_) =>
                            ProjectLiveMeetingsScreen(projectId: project.id),
                      ),
                    ),
              ),
            if (!state.isFromCache &&
                !state.isRefreshing &&
                project.name.trim().isNotEmpty &&
                PermissionRoutePolicy.canOpen(
                  AppRoutes.graph, PermissionRuntime.instance.cubit.allows,
                ))
              IconButton(
                tooltip: 'Search knowledge graph for this project',
                icon: const Icon(Icons.hub_outlined),
                onPressed: () {
                  final access = PermissionRuntime.instance.cubit.state.snapshot;
                  if (access == null ||
                      !PermissionRoutePolicy.canOpen(AppRoutes.graph, access.allows)) {
                    return;
                  }
                  context.push(
                    AppRoutes.graph,
                    extra: ProjectGraphSearch(project.name, access),
                  );
                },
              ),
            if (TraceabilityRepository.canRead(
              PermissionRuntime.instance.cubit.allows,
            ))
              IconButton(
                tooltip: 'Requirements traceability',
                icon: const Icon(Icons.account_tree_outlined),
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => TraceabilityScreen(projectId: project.id),
                  ),
                ),
              ),
            if (PermissionRuntime.instance.cubit.allows('Projects.Read') &&
                PermissionRuntime.instance.cubit.allows('Jira.Read') &&
                PermissionRuntime.instance.cubit.allows('Tasks.Read'))
              PopupMenuButton<String>(
                tooltip: 'Jira issues',
                icon: const Icon(Icons.task_alt),
                onSelected: (value) {
                  if (value == 'bugs') {
                    ProjectOverlays.showBugs(context, project.id);
                  } else {
                    ProjectOverlays.showTasks(context, project.id);
                  }
                },
                itemBuilder: (_) => const [
                  PopupMenuItem(value: 'tasks', child: Text('Project tasks')),
                  PopupMenuItem(value: 'bugs', child: Text('Project bugs')),
                ],
              ),
            if (PermissionRuntime.instance.cubit.allows('Projects.Update'))
              IconButton(
                tooltip: 'Edit project',
                onPressed: cubit.canChangeStatus
                    ? () => _editProject(project)
                    : null,
                icon: const Icon(Icons.edit_outlined),
              ),
            if (MediaQuery.sizeOf(context).width > 760)
              IconButton(
                tooltip: 'Refresh project',
                onPressed: state.isRefreshing ? null : cubit.refresh,
                icon: const Icon(Icons.refresh_rounded),
              ),
          ],
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (state.isFromCache || state.isRefreshing)
                ProjectCacheIndicator(isRefreshing: state.isRefreshing),

              ProjectDetailsTabs(controller: _tabController),
              const SizedBox(height: 10),

              Expanded(
                child: TabBarView(
                  controller: _tabController,
                  children: [
                    ProjectOverview(
                      project: project,
                      onRefresh: cubit.refresh,
                      onChangeStatus:
                          !state.isFromCache &&
                              !state.isRefreshing &&
                              PermissionRuntime.instance.cubit.allows(
                                'Projects.Update',
                              )
                          ? () => _chooseStatus(project)
                          : null,
                      githubIntegration: _buildGitHubIntegration(project),
                      teamSection: _buildProjectMembers(project),
                    ),

                    ProjectSectionSwitcher(
                      sections: {
                        if (PermissionRuntime.instance.cubit.allows(
                          'GitHub.ReadActivity',
                        )) ...{
                          'Pull requests': (_) => _buildGitHubActivity(
                            project,
                            GitHubActivityKind.pullRequest,
                          ),
                          'Commits': (_) => _buildGitHubActivity(
                            project,
                            GitHubActivityKind.commit,
                          ),
                        },
                      },
                      emptyMessage: 'GitHub activity is restricted.',
                    ),
                    _buildConstrainedContent(
                      ProjectSectionSwitcher(
                        sections: {
                          if (PermissionRuntime.instance.cubit.allows(
                            'Meetings.ReadPending',
                          ))
                            'All accessible': (_) =>
                                ProjectTeamNotesSection(projectId: project.id),
                          if (PermissionRuntime.instance.cubit.allows(
                            'Meetings.ReadApproved',
                          ))
                            'Published': (_) => ProjectTeamNotesSection(
                              projectId: project.id,
                              publishedOnly: true,
                            ),
                        },
                        emptyMessage: 'Meeting notes are restricted.',
                      ),
                    ),
                    ProjectKnowledgeSection(
                      projectId: project.id,
                      clientId: project.clientId,
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Future<void> _editProject(ProjectApiModel project) async {
    final cubit = context.read<ProjectDetailsCubit>();
    if (!cubit.canChangeStatus) return;
    final access = PermissionRuntime.instance.cubit.state;
    if (!access.allows('Projects.Update')) return;
    final result =
        await showDialog<
          ({String name, String? description, ProjectApiStatus status})
        >(
          context: context,
          builder: (_) => PermissionDetailBoundary(
            access: access,
            child: ProjectEditDialog(project: project),
          ),
        );
    if (!mounted || result == null) return;
    final message = await cubit.editProject(
      project,
      name: result.name,
      description: result.description,
      status: result.status,
    );
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message ?? 'Project updated.')));
  }

  Future<void> _chooseStatus(ProjectApiModel project) async {
    final cubit = context.read<ProjectDetailsCubit>();
    if (!cubit.canChangeStatus) return;
    final selected = await showModalBottomSheet<ProjectApiStatus>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const ListTile(
                title: Text('Change project status'),
                subtitle: Text('Choose the new status for this project.'),
              ),
              for (final status in ProjectApiStatus.values.where(
                (s) => s != ProjectApiStatus.unknown,
              ))
                ListTile(
                  title: Text(status.label),
                  trailing: status == project.status
                      ? const Icon(Icons.check_rounded)
                      : null,
                  onTap: () => Navigator.pop(sheetContext, status),
                ),
            ],
          ),
        ),
      ),
    );
    if (!mounted || selected == null || selected == project.status) return;
    final message = await cubit.changeStatus(project, selected);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message ?? 'Project status updated.')),
    );
  }

  Widget _buildGitHubIntegration(ProjectApiModel project) {
    return ValueListenableBuilder<UserModel?>(
      valueListenable: CurrentUserService.instance.userNotifier,
      builder: (context, user, _) {
        if (user == null ||
            project.id.isEmpty ||
            !PermissionRuntime.instance.cubit.allows('GitHub.ReadActivity')) {
          return const SizedBox.shrink();
        }

        return ProjectGitHubIntegrationSection(
          key: ValueKey('${user.id}-${user.tenantId}-${project.id}'),
          projectId: project.id,
          canManage: PermissionRuntime.instance.cubit.allows(
            'GitHub.ManageBindings',
          ),
        );
      },
    );
  }

  Widget _buildGitHubActivity(
    ProjectApiModel project,
    GitHubActivityKind kind,
  ) {
    if (!PermissionRuntime.instance.cubit.allows('GitHub.ReadActivity')) {
      return const ProjectUnavailableTab(
        icon: Icons.lock_outline,
        title: 'Activity restricted',
        message: 'Your current permissions do not allow GitHub activity.',
      );
    }
    return GitHubActivitySection(
      key: ValueKey('${project.id}-${kind.apiValue}'),
      projectId: project.id,
      kind: kind,
    );
  }

  Widget _buildProjectMembers(ProjectApiModel project) {
    return ValueListenableBuilder<UserModel?>(
      valueListenable: CurrentUserService.instance.userNotifier,
      builder: (context, user, _) {
        if (user == null ||
            user.id.isEmpty ||
            user.tenantId?.isNotEmpty != true) {
          return const SizedBox.shrink();
        }

        return ProjectMembersSection(
          key: ValueKey(
            '${user.tenantId}-${user.id}-'
            '${user.role}-${project.id}',
          ),
          projectId: project.id,
        );
      },
    );
  }

  Widget _buildConstrainedContent(Widget child) {
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 900),
        child: child,
      ),
    );
  }
}
