import 'package:syntrace/shared/widgets/design_system/workspace_motion.dart';
import 'package:syntrace/shared/widgets/layouts/directory_search.dart';
import 'package:syntrace/features/projects/data/models/project_api_model.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:syntrace/core/permissions/permission_runtime.dart';
import 'package:syntrace/core/permissions/permission_route_policy.dart';
import 'package:syntrace/core/router/routes.dart';
import 'package:syntrace/features/projects/presentation/cubit/projects_cubit.dart';
import 'package:syntrace/features/projects/presentation/cubit/projects_state.dart';
import 'package:syntrace/shared/widgets/design_system/workspace_directory.dart';
import 'package:syntrace/shared/widgets/design_system/workspace_record_row.dart';
import 'package:syntrace/shared/widgets/layouts/app_page_scaffold.dart';
import 'package:syntrace/shared/widgets/web_icon.dart';

/// Reuses the existing authorized project state rather than making a new API.
class ProjectWorkflowScreen extends StatefulWidget {
  const ProjectWorkflowScreen({super.key, required this.traceability});
  final bool traceability;

  @override
  State<ProjectWorkflowScreen> createState() => _WorkflowState();
}

class _WorkflowState extends State<ProjectWorkflowScreen>
    with DirectorySearch<ProjectWorkflowScreen> {
  bool get traceability => widget.traceability;
  String _term = '';

  @override
  String get searchHint => 'Search projects';

  @override
  void searchDirectory(String value) {
    if (mounted && value != _term) setState(() => _term = value);
  }

  @override
  Widget build(BuildContext context) {
    final route = traceability
        ? AppRoutes.traceability
        : AppRoutes.liveMeetings;
    final cubit = context.read<ProjectsCubit>();
    return BlocBuilder<ProjectsCubit, ProjectsState>(
      builder: (context, state) {
        final projects = state is ProjectsLoaded
            ? state.projects
            : const <ProjectApiModel>[];
        final ready =
            state is ProjectsLoaded &&
            !state.isFromCache &&
            !state.isRefreshing;
        final term = _term.trim().toLowerCase();
        final visible = !ready
            ? const <ProjectApiModel>[]
            : term.isEmpty
            ? projects
            : projects.where((project) =>
                project.name.toLowerCase().contains(term) ||
                (project.description ?? '').toLowerCase().contains(term)
              ).toList();
        return AppPageScaffold(
          searchBar: ready && inlineSearch && projects.isNotEmpty
              ? TextField(
                  controller: directoryController,
                  onChanged: searchDirectory,
                  textInputAction: TextInputAction.search,
                  decoration: InputDecoration(
                    hintText: searchHint,
                    prefixIcon: const WebIcon(Icons.search),
                    suffixIcon: _term.isEmpty ? null : IconButton(
                      tooltip: 'Clear search',
                      onPressed: () {
                        directoryController.clear();
                        searchDirectory('');
                      },
                      icon: const WebIcon(Icons.close),
                    ),
                  ),
                )
              : null,
          title: traceability ? 'Traceability' : 'Live meetings',
          subtitle: traceability
              ? 'Explore requirements and their linked engineering evidence.'
              : 'Manage meeting rooms and join active sessions.',
          actions: [
            IconButton(
              tooltip: 'Refresh projects',
              onPressed: state is ProjectsLoading ? null : cubit.refresh,
              icon: const WebIcon(Icons.refresh),
            ),
          ],
          child: WorkspaceDirectory(
            title: 'Choose a project',
            trailing: ready ? Text('${visible.length} of ${projects.length}') : null,
            child: state is ProjectsLoading || state is ProjectsInitial
                ? const Center(child: CircularProgressIndicator())
                : state is ProjectsError
                ? Center(
                    child: TextButton(
                      onPressed: cubit.refresh,
                      child: const Text('Unable to load projects. Retry'),
                    ),
                  )
                : !ready
                ? Center(
                    child: TextButton(
                      onPressed: cubit.refresh,
                      child: const Text('Refresh to verify project access'),
                    ),
                  )
                : projects.isEmpty
                ? const Center(child: Text('No accessible projects'))
                : visible.isEmpty
                ? Center(
                    child: TextButton(
                      onPressed: () {
                        directoryController.clear();
                        searchDirectory('');
                      },
                      child: const Text('No matching projects · Clear search'),
                    ),
                  )
                : RefreshIndicator(
                    onRefresh: cubit.refresh,
                    child: ListView.separated(
                      padding: const EdgeInsets.all(10),
                      physics: const AlwaysScrollableScrollPhysics(),
                      itemCount: visible.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 6),
                      itemBuilder: (context, i) {
                        final project = visible[i];
                        return WorkspaceArrival(
                          index: i,
                          child: WorkspaceRecordRow(
                            title: project.name,
                            subtitle: project.description ?? '',
                            icon: Icons.folder_outlined,
                            status: Text(
                              traceability ? 'View requirements' : 'Open rooms',
                            ),
                            onTap: () {
                              if (!PermissionRoutePolicy.canOpen(
                                route,
                                PermissionRuntime.instance.cubit.allows,
                              )) {
                                return;
                              }
                              context.push(
                                traceability
                                    ? '${AppRoutes.traceability}/${Uri.encodeComponent(project.id)}'
                                    : AppRoutes.projectLiveMeetings(project.id),
                              );
                            },
                          ),
                        );
                      },
                    ),
                  ),
          ),
        );
      },
    );
  }
}

/// Requests the project list only while picking. Cached names never authorize
/// entry into a project and a permission change invalidates an open sheet.
Future<ProjectApiModel?> chooseWorkspaceProject(
  BuildContext context, {
  bool requireClient = false,
}) async {
  final permissions = PermissionRuntime.instance.cubit;
  final access = permissions.state;
  bool valid() => identical(access, permissions.state) &&
      access.allows('Projects.Read');
  if (!valid()) return null;
  final choice = await showModalBottomSheet<ProjectApiModel>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    constraints: const BoxConstraints(maxWidth: 620),
    builder: (sheet) => Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(sheet).bottom),
      child: SafeArea(
        top: false,
        child: SizedBox(
          height: MediaQuery.sizeOf(sheet).height * .8,
          child: StreamBuilder(
            stream: permissions.stream,
            builder: (context, _) {
              if (!valid()) {
                return Center(
                  child: TextButton(
                    onPressed: () => Navigator.pop(sheet),
                    child: const Text('Access changed · Close'),
                  ),
                );
              }
              return BlocProvider(
                create: (_) => ProjectsCubit()..loadProjects(),
                child: BlocBuilder<ProjectsCubit, ProjectsState>(
                  builder: (context, state) {
                    if (state is ProjectsLoading || state is ProjectsInitial ||
                        (state is ProjectsLoaded && state.isRefreshing)) {
                      return const Center(child: CircularProgressIndicator());
                    }
                    if (state is! ProjectsLoaded || state.isFromCache ||
                        state.isStale || state.syncError != null) {
                      return Center(
                        child: TextButton(
                          onPressed: context.read<ProjectsCubit>().refresh,
                          child: const Text('Could not verify projects · Retry'),
                        ),
                      );
                    }
                    return ProjectChoices(
                      projects: state.projects,
                      requireClient: requireClient,
                      onClose: () => Navigator.pop(sheet),
                      onSelected: (project) {
                        if (valid() && identical(context.read<ProjectsCubit>().state, state)) {
                          Navigator.pop(sheet, project);
                        }
                      },
                    );
                  },
                ),
              );
            },
          ),
        ),
      ),
    ),
  );
  return valid() ? choice : null;
}

class ProjectChoices extends StatefulWidget {
  const ProjectChoices({
    super.key,
    required this.projects,
    required this.onSelected,
    required this.onClose,
    this.requireClient = false,
  });

  final List<ProjectApiModel> projects;
  final ValueChanged<ProjectApiModel> onSelected;
  final VoidCallback onClose;
  final bool requireClient;

  @override
  State<ProjectChoices> createState() => _ProjectChoicesState();
}

class _ProjectChoicesState extends State<ProjectChoices> {
  final _query = TextEditingController();
  String _term = '';
  late List<(ProjectApiModel, String)> _index = _buildIndex();

  List<(ProjectApiModel, String)> _buildIndex() => [
    for (final p in widget.projects)
      if (p.id.trim().isNotEmpty &&
          (!widget.requireClient || p.clientId.trim().isNotEmpty))
        (p, '${p.name}\n${p.description ?? ""}'.toLowerCase()),
  ];

  @override
  void didUpdateWidget(ProjectChoices oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.projects != widget.projects ||
        oldWidget.requireClient != widget.requireClient) {
      _index = _buildIndex();
    }
  }

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  void _search(String value) {
    final term = value.trim().toLowerCase();
    if (term != _term) setState(() => _term = term);
  }

  @override
  Widget build(BuildContext context) {
    final visible = [
      for (final (project, text) in _index)
        if (_term.isEmpty || text.contains(_term)) project,
    ];
    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 20),
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      itemCount: 1 + (visible.isEmpty ? 1 : visible.length),
      itemBuilder: (context, index) {
        if (index == 0) {
          return Column(
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text('Choose a project',
                      style: Theme.of(context).textTheme.titleMedium),
                  ),
                  IconButton(
                    tooltip: 'Close',
                    onPressed: widget.onClose,
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
              TextField(
                controller: _query,
                onChanged: _search,
                textInputAction: TextInputAction.search,
                decoration: InputDecoration(
                  prefixIcon: const Icon(Icons.search),
                  hintText: 'Search projects',
                  suffixIcon: _term.isEmpty ? null : IconButton(
                    tooltip: 'Clear search',
                    onPressed: () {
                      _query.clear();
                      _search('');
                    },
                    icon: const Icon(Icons.clear),
                  ),
                ),
              ),
              const SizedBox(height: 8),
            ],
          );
        }
        if (visible.isEmpty) {
          return Text(_term.isEmpty
              ? 'No accessible projects.'
              : 'No matching projects.');
        }
        final project = visible[index - 1];
        return WorkspaceArrival(
          index: index - 1,
          child: ListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: 6),
            leading: const Icon(Icons.folder_outlined),
            title: Text(project.name, maxLines: 2, overflow: TextOverflow.ellipsis),
            subtitle: (project.description ?? '').trim().isEmpty
                ? null
                : Text(project.description!, maxLines: 1, overflow: TextOverflow.ellipsis),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => widget.onSelected(project),
          ),
        );
      },
    );
  }
}
