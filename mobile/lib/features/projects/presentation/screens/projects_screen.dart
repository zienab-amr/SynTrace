import 'package:syntrace/shared/widgets/design_system/directory_panel.dart';
import 'package:syntrace/shared/widgets/layouts/directory_search.dart';
import 'package:syntrace/core/permissions/permission_cubit.dart';
import '../cubit/clients_cubit.dart';
import '../widgets/create_project/create_client_dialog.dart';
import 'package:syntrace/core/permissions/permission_detail_boundary.dart';
import '../cubit/clients_state.dart';
import '../../data/models/project_client_model.dart';
import 'package:syntrace/shared/widgets/design_system/workspace_directory.dart';
import '../../data/models/project_api_model.dart';
import 'package:syntrace/shared/widgets/web_icon.dart';
import 'package:syntrace/core/permissions/project_permission_policy.dart';
import 'package:syntrace/core/permissions/permission_runtime.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';

import 'package:syntrace/core/models/user_model.dart';
import 'package:syntrace/core/router/routes.dart';
import 'package:syntrace/core/services/current_user_service.dart';
import 'package:syntrace/features/projects/presentation/widgets/projects_filters.dart';

import 'package:syntrace/shared/widgets/empty_state_view.dart';
import 'package:syntrace/shared/widgets/error_state_view.dart';
import 'package:syntrace/shared/widgets/layouts/app_page_scaffold.dart';

import '../cubit/projects_cubit.dart';
import '../cubit/projects_state.dart';

import '../widgets/create_buttom.dart';
import '../widgets/projects_grid.dart';

class ProjectsScreen extends StatefulWidget {
  const ProjectsScreen({super.key, this.initialSearch});
  final String? initialSearch;

  @override
  State<ProjectsScreen> createState() => _ProjectsScreenState();
}

class _ProjectsScreenState extends State<ProjectsScreen>
    with DirectorySearch<ProjectsScreen> {
  String? _clientId;

  @override
  String get searchHint => 'Search projects…';

  @override
  void searchDirectory(String value) {
    if (mounted) context.read<ProjectsCubit>().search(value);
  }

  @override
  void initState() {
    super.initState();

    final cubit = context.read<ProjectsCubit>();
    cubit.loadProjects();
    final initial = widget.initialSearch;
    if (initial != null) {
      directoryController.text = initial;
      cubit.search(initial);
    }
  }

  @override
  Widget build(BuildContext context) {
    final permission = context.watch<PermissionCubit>().state;
    final readClients = ProjectPermissionPolicy.canReadClients(permission.allows);
    if (!readClients) return _page(const []);
    return BlocProvider<ClientsCubit>(
      create: (_) => ClientsCubit()..load(),
      child: BlocBuilder<ClientsCubit, ClientsState>(
        builder: (context, clients) => _page(
          clients.clients ?? const [],
          directory: context.read<ClientsCubit>(),
        ),
      ),
    );
  }

  Widget _page(List<ProjectClientModel> clients, {ClientsCubit? directory}) {
    final names = {for (final client in clients) client.id: client.name};
    final activeClient = names.containsKey(_clientId) ? _clientId : null;
    return ValueListenableBuilder<UserModel?>(
      valueListenable: CurrentUserService.instance.userNotifier,
      builder: (context, user, _) {
        final canCreate = ProjectPermissionPolicy.canCreateProject(
          PermissionRuntime.instance.cubit.allows,
        );

        return BlocBuilder<ProjectsCubit, ProjectsState>(
          builder: (context, state) {
            final projects = state is ProjectsLoaded
                ? (activeClient == null ? state.projects : state.projects
                    .where((p) => p.clientId == activeClient).toList())
                : const <ProjectApiModel>[];
            return AppPageScaffold(
              title: 'Projects',
              subtitle:
                  'Track project ownership, delivery status, Jira mapping and connected knowledge.',
              maxContentWidth: 1200,
              onRefresh: context.read<ProjectsCubit>().refresh,
              actions: [
                if (!inlineSearch)
                  IconButton(
                    tooltip: 'Refresh projects',
                    onPressed: state is ProjectsLoading ||
                        (state is ProjectsLoaded && state.isRefreshing)
                        ? null : context.read<ProjectsCubit>().refresh,
                    icon: const WebIcon(Icons.refresh, size: 19),
                  ),
                if (ProjectPermissionPolicy.canReadClients(
                  PermissionRuntime.instance.cubit.allows,
                ))
                  OutlinedButton.icon(
                    icon: const WebIcon(Icons.people_outline, size: 16),
                    label: const Text('Clients'),
                    onPressed: () => context.push('/projects/clients'),
                  ),
                if (directory != null && directory.state.canMutate &&
                    PermissionRuntime.instance.cubit.allows('Clients.Create'))
                  IconButton.outlined(
                    tooltip: 'New client',
                    icon: const Icon(Icons.person_add_alt_1_outlined, size: 19),
                    onPressed: () async {
                      if (!directory.state.canMutate) return;
                      final created = await CreateClientDialog.show(context);
                      if (!mounted || directory.isClosed || created == null) return;
                      await directory.load();
                    },
                  ),
                if (canCreate) const CreateButton(),
              ],
              summary:
                  state is ProjectsLoaded
                  ? WorkspaceDirectoryMetrics(
                      metrics: [
                        ('All projects', state.totalCount),
                        (
                          'In progress',
                          state.statusCounts[ProjectApiStatus.inProgress],
                        ),
                        (
                          'Completed',
                          state.statusCounts[ProjectApiStatus.completed],
                        ),
                        (
                          'On hold',
                          state.statusCounts[ProjectApiStatus.onHold],
                        ),
                      ],
                    )
                  : null,
              searchBar: DirectoryPanel(
                kind: DirectoryKind.projects,
                count: state is ProjectsLoaded ? projects.length : null,
                cached: state is ProjectsLoaded && state.isFromCache,
                search: inlineSearch ? _buildSearchBar() : null,
                filters: state is ProjectsLoaded
                    ? _filters(state, names, activeClient) : null,
              ),
              bodySlivers: _buildContent(state, canCreate, projects, names),
            );
          },
        );
      },
    );
  }

  Widget _filters(ProjectsLoaded state, Map<String, String> names,
      String? activeClient) {
    final status = ProjectStatusFilter(
      selectedStatus: state.selectedStatus,
      onChanged: context.read<ProjectsCubit>().filterByStatus,
    );
    if (inlineSearch) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(child: status),
              if (names.isNotEmpty)
                IconButton(
                  tooltip: 'Filter by client',
                  icon: Badge(
                    isLabelVisible: activeClient != null,
                    child: const Icon(Icons.tune_rounded),
                  ),
                  onPressed: () => _pickClient(names, activeClient),
                ),
            ],
          ),
          if (state.hasActiveFilters || activeClient != null)
            Row(
              children: [
                Expanded(
                  child: Text(
                    activeClient == null ? 'Filters applied' : names[activeClient]!,
                    style: Theme.of(context).textTheme.labelMedium,
                    overflow: TextOverflow.ellipsis,
                    maxLines: 2,
                  ),
                ),
                TextButton(
                  onPressed: _clearFilters,
                  child: const Text('Clear filters'),
                ),
              ],
            ),
        ],
      );
    }
    return LayoutBuilder(builder: (context, box) {
      final wide = box.maxWidth >= 540 &&
          MediaQuery.textScalerOf(context).scale(12) <= 15;
      return Wrap(spacing: 10, runSpacing: 10,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          SizedBox(width: wide ? 184 : box.maxWidth, child: status),
          if (names.isNotEmpty)
            SizedBox(width: wide ? 180 : box.maxWidth,
              child: DropdownButtonFormField<String>(
                key: ValueKey(activeClient),
                initialValue: activeClient,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Client', isDense: true),
                items: [
                  const DropdownMenuItem<String>(value: null, child: Text('All clients')),
                  for (final client in names.entries)
                    DropdownMenuItem(value: client.key,
                      child: Text(client.value, overflow: TextOverflow.ellipsis)),
                ],
                onChanged: (id) => setState(() => _clientId = id),
              )),
          if (wide || state.hasActiveFilters || activeClient != null)
            TextButton(
              onPressed: state.hasActiveFilters || activeClient != null
                  ? _clearFilters : null,
              child: const Text('Clear filters'),
            ),
        ]);
    });
  }

  List<Widget> _buildContent(ProjectsState state, bool canCreate,
      List<ProjectApiModel> projects, Map<String, String> names) {
    if (state is ProjectsInitial || state is ProjectsLoading) {
      return [
        const SliverToBoxAdapter(
          child: Center(child: CircularProgressIndicator()),
        ),
      ];
    }
    if (state is ProjectsError) {
      return [
        SliverToBoxAdapter(
          child: ErrorStateView(
            message: state.message,
            onRetry: context.read<ProjectsCubit>().refresh,
          ),
        ),
      ];
    }
    if (state is ProjectsLoaded) {
      if (projects.isEmpty) {
        return [SliverToBoxAdapter(child: _buildEmptyState(state, canCreate))];
      }
      return [
        if (state.isRefreshing)
          const SliverToBoxAdapter(child: LinearProgressIndicator()),
        if (state.syncError != null)
          SliverToBoxAdapter(child: Text(state.syncError!)),
        ProjectsGrid(
          asSliver: true,
          projects: projects,
          clientNames: names,
          onProjectTap: (project) => context.push(
            AppRoutes.projectDetailsById(Uri.encodeComponent(project.id)),
          ),
        ),
      ];
    }
    return [];
  }

  Widget _buildEmptyState(ProjectsLoaded state, bool canCreate) {
    final hasFilters = state.hasActiveFilters || _clientId != null;

    return EmptyStateView(
      icon: hasFilters ? Icons.search_off_rounded : Icons.folder_open_outlined,
      title: hasFilters ? 'No matching projects' : 'No projects yet',
      message: hasFilters
          ? 'Try another search or change the status filter.'
          : canCreate
          ? 'Create a project to get started.'
          : 'No projects are currently available to you.',
      actionLabel: hasFilters
          ? 'Clear filters'
          : MediaQuery.sizeOf(context).width > 760
          ? 'Refresh'
          : null,
      onAction: () {
        if (hasFilters) {
          _clearFilters();
        } else {
          context.read<ProjectsCubit>().refresh();
        }
      },
    );
  }

  Widget _buildSearchBar() {
    return ValueListenableBuilder<TextEditingValue>(
      valueListenable: directoryController,
      builder: (context, value, _) {
        return TextField(
          controller: directoryController,
          onChanged: context.read<ProjectsCubit>().search,
          decoration: InputDecoration(
            hintText: 'Search projects...',
            prefixIcon: const WebIcon(Icons.search_rounded),
            suffixIcon: value.text.isEmpty
                ? null
                : IconButton(
                    tooltip: 'Clear search',
                    onPressed: () {
                      directoryController.clear();

                      context.read<ProjectsCubit>().search('');
                    },
                    icon: const WebIcon(Icons.close_rounded),
                  ),
          ),
        );
      },
    );
  }

  Future<void> _pickClient(Map<String, String> names, String? activeId) async {
    final access = PermissionRuntime.instance.cubit.state;
    if (!ProjectPermissionPolicy.canReadClients(access.allows)) return;
    final id = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      constraints: const BoxConstraints(maxWidth: 560),
      builder: (sheet) => Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(sheet).bottom),
        child: SafeArea(
          top: false,
          child: SizedBox(
            height: MediaQuery.sizeOf(sheet).height * .72,
            child: PermissionDetailBoundary(
              access: access,
              child: ClientFilterSheet(
                clients: names,
                selectedId: activeId,
                onSelect: (value) => Navigator.pop(sheet, value),
              ),
            ),
          ),
        ),
      ),
    );
    if (!mounted || id == null || access.snapshot == null ||
        !identical(access, PermissionRuntime.instance.cubit.state)) {
      return;
    }
    setState(() => _clientId = id.isEmpty ? null : id);
  }

  void _clearFilters() {
    setState(() => _clientId = null);
    directoryController.clear();

    context.read<ProjectsCubit>().clearFilters();
  }
}
