import 'package:syntrace/features/projects/data/models/project_api_model.dart';
import 'package:flutter/material.dart';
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
class ProjectWorkflowScreen extends StatelessWidget {
  const ProjectWorkflowScreen({super.key, required this.traceability});
  final bool traceability;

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
        return AppPageScaffold(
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
                : RefreshIndicator(
                    onRefresh: cubit.refresh,
                    child: ListView.separated(
                      padding: const EdgeInsets.all(10),
                      physics: const AlwaysScrollableScrollPhysics(),
                      itemCount: projects.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 6),
                      itemBuilder: (context, i) {
                        final project = projects[i];
                        return WorkspaceRecordRow(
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
