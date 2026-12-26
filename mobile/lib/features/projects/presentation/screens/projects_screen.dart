import 'package:syntrace/shared/widgets/design_system/workspace_directory.dart';
import '../../data/models/project_api_model.dart';
import 'package:syntrace/shared/widgets/web_icon.dart';
import 'package:syntrace/core/permissions/project_permission_policy.dart';
import 'package:syntrace/core/permissions/permission_runtime.dart';
import 'package:flutter/material.dart';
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

class _ProjectsScreenState extends State<ProjectsScreen> {
  final _searchController = TextEditingController();

  @override
  void initState() {
    super.initState();

    final cubit = context.read<ProjectsCubit>();
    cubit.loadProjects();
    final initial = widget.initialSearch;
    if (initial != null) {
      _searchController.text = initial;
      cubit.search(initial);
    }
  }

  @override
  void dispose() {
    _searchController.dispose();

    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<UserModel?>(
      valueListenable: CurrentUserService.instance.userNotifier,
      builder: (context, user, _) {
        final canCreate = ProjectPermissionPolicy.canCreateProject(
          PermissionRuntime.instance.cubit.allows,
        );

        return BlocBuilder<ProjectsCubit, ProjectsState>(
          builder: (context, state) {
            return AppPageScaffold(
              title: 'Projects',
              subtitle:
                  'Track project ownership, delivery status, Jira mapping and connected knowledge.',
              maxContentWidth: 1200,
              onRefresh: context.read<ProjectsCubit>().refresh,
              actions: [
                if (ProjectPermissionPolicy.canReadClients(
                  PermissionRuntime.instance.cubit.allows,
                ))
                  OutlinedButton.icon(
                    icon: const WebIcon(Icons.people_outline, size: 16),
                    label: const Text('Clients'),
                    onPressed: () => context.push('/projects/clients'),
                  ),
                if (canCreate) const CreateButton(),
              ],
              summary:
                  state is ProjectsLoaded &&
                      MediaQuery.sizeOf(context).width > 760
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
              searchBar: LayoutBuilder(
                builder: (context, bounds) {
                  final search = _buildSearchBar();
                  if (state is! ProjectsLoaded) return search;
                  final filters = ProjectStatusFilter(
                    selectedStatus: state.selectedStatus,
                    onChanged: context.read<ProjectsCubit>().filterByStatus,
                  );
                  if (bounds.maxWidth >= 580 &&
                      MediaQuery.textScalerOf(context).scale(1) <= 1.2) {
                    return Row(
                      children: [
                        Expanded(flex: 3, child: search),
                        const SizedBox(width: 20),
                        Expanded(flex: 2, child: filters),
                      ],
                    );
                  }
                  return Column(
                    children: [search, const SizedBox(height: 8), filters],
                  );
                },
              ),
              bodySlivers: _buildContent(state, canCreate),
            );
          },
        );
      },
    );
  }

  List<Widget> _buildContent(ProjectsState state, bool canCreate) {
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
      if (state.projects.isEmpty) {
        return [SliverToBoxAdapter(child: _buildEmptyState(state, canCreate))];
      }
      return [
        SliverToBoxAdapter(
          child: _ProjectsResultHeader(
            visibleCount: state.projects.length,
            totalCount: state.totalCount ?? state.projects.length,
            hasFilters: state.hasActiveFilters,
            onRefresh: context.read<ProjectsCubit>().refresh,
          ),
        ),
        const SliverToBoxAdapter(child: SizedBox(height: 8)),
        ProjectsGrid(
          asSliver: true,
          projects: state.projects,
          onProjectTap: (project) => context.push(
            AppRoutes.projectDetailsById(Uri.encodeComponent(project.id)),
          ),
        ),
      ];
    }
    return [];
  }

  Widget _buildEmptyState(ProjectsLoaded state, bool canCreate) {
    final hasFilters = state.hasActiveFilters;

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
      valueListenable: _searchController,
      builder: (context, value, _) {
        return TextField(
          controller: _searchController,
          onChanged: context.read<ProjectsCubit>().search,
          decoration: InputDecoration(
            hintText: 'Search projects...',
            prefixIcon: const WebIcon(Icons.search_rounded),
            suffixIcon: value.text.isEmpty
                ? null
                : IconButton(
                    tooltip: 'Clear search',
                    onPressed: () {
                      _searchController.clear();

                      context.read<ProjectsCubit>().search('');
                    },
                    icon: const WebIcon(Icons.close_rounded),
                  ),
          ),
        );
      },
    );
  }

  void _clearFilters() {
    _searchController.clear();

    context.read<ProjectsCubit>().clearFilters();
  }
}

class _ProjectsResultHeader extends StatelessWidget {
  final int visibleCount;
  final int totalCount;
  final bool hasFilters;
  final VoidCallback onRefresh;

  const _ProjectsResultHeader({
    required this.visibleCount,
    required this.totalCount,
    required this.hasFilters,
    required this.onRefresh,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Row(
      children: [
        Expanded(
          child: Text(
            hasFilters
                ? '$visibleCount of $totalCount projects'
                : '$totalCount projects',
            style: theme.textTheme.labelMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ),
        if (MediaQuery.sizeOf(context).width > 760)
          IconButton(
            tooltip: 'Refresh projects',
            onPressed: onRefresh,
            icon: const WebIcon(Icons.refresh_rounded, size: 20),
          ),
      ],
    );
  }
}
