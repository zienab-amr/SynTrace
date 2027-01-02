import 'package:syntrace/shared/widgets/design_system/directory_panel.dart';
import 'package:syntrace/shared/widgets/design_system/workspace_motion.dart';
import 'package:syntrace/shared/widgets/design_system/workspace_record_row.dart';
import 'package:syntrace/shared/widgets/design_system/app_status_badge.dart';
import 'package:material_ui/material_ui.dart';
import '../../data/models/project_api_model.dart';
import 'project_card.dart';

class ProjectsGrid extends StatelessWidget {
  final List<ProjectApiModel> projects;
  final void Function(ProjectApiModel project)? onProjectTap;
  final Future<void> Function()? onRefresh;
  final bool asSliver;
  final Map<String, String> clientNames;

  const ProjectsGrid({
    super.key,
    required this.projects,
    this.onProjectTap,
    this.onRefresh,
    this.asSliver = false,
    this.clientNames = const {},
  });

  @override
  Widget build(BuildContext context) => asSliver
      ? SliverLayoutBuilder(
          builder: (context, constraints) =>
              _content(context, constraints.crossAxisExtent),
        )
      : LayoutBuilder(
          builder: (context, constraints) =>
              _content(context, constraints.maxWidth),
        );

  Widget _content(BuildContext context, double width) {
    final usable =
        width / MediaQuery.textScalerOf(context).scale(1).clamp(1.0, 1.6);
    if (useTable(context, width) ||
        (usable >= 560 && MediaQuery.sizeOf(context).width > 760)) {
      Widget row(BuildContext context, int index) {
        final project = projects[index];
        return WorkspaceRecordRow(
          key: ValueKey(project.id),
          directory: DirectoryKind.projects,
          contact: clientNames[project.clientId],
          last: index == projects.length - 1,
          title: project.name,
          subtitle: project.description?.trim() ?? '',
          icon: Icons.folder_outlined,
          metadata: AppStatusBadge(
            label: project.hasJiraProject ? 'Jira linked' : 'Jira not linked',
            showDot: false,
            tone: project.hasJiraProject
                ? AppStatusTone.info
                : AppStatusTone.neutral,
          ),
          status: AppStatusBadge(
            label: project.status?.label ?? 'Status unavailable',
            tone: switch (project.status) {
              ProjectApiStatus.completed => AppStatusTone.success,
              ProjectApiStatus.inProgress => AppStatusTone.info,
              ProjectApiStatus.onHold => AppStatusTone.warning,
              ProjectApiStatus.cancelled => AppStatusTone.error,
              _ => AppStatusTone.neutral,
            },
          ),
          onTap: onProjectTap == null ? null : () => onProjectTap!(project),
        );
      }

      if (asSliver) {
        return SliverList.builder(
          itemCount: projects.length,
          itemBuilder: (context, index) => WorkspaceArrival(
            index: index,
            child: WorkspaceHover(child: row(context, index)),
          ),
        );
      }
      final list = ListView.separated(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.all(10),
        itemCount: projects.length,
        separatorBuilder: (_, _) => const SizedBox(height: 5),
        itemBuilder: row,
      );
      return onRefresh == null
          ? list
          : RefreshIndicator(onRefresh: onRefresh!, child: list);
    }
    final columns = usable >= 1020
        ? 3
        : usable >= 680
        ? 2
        : 1;
    final rows = (projects.length / columns).ceil();
    Widget card(int position) {
      if (position >= projects.length) return const SizedBox.shrink();
      final project = projects[position];
      return ProjectCard(
        key: ValueKey(project.id),
        project: project,
        onTap: onProjectTap == null ? null : () => onProjectTap!(project),
      );
    }

    Widget row(BuildContext context, int index) => columns == 1
        ? card(index)
        : Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (var column = 0; column < columns; column++) ...[
                if (column > 0) const SizedBox(width: 12),
                Expanded(child: card(index * columns + column)),
              ],
            ],
          );
    if (asSliver) {
      return SliverList.builder(
        itemCount: rows,
        itemBuilder: (context, index) => Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: WorkspaceArrival(index: index, child: row(context, index)),
        ),
      );
    }
    final list = ListView.separated(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.symmetric(vertical: 8),
      itemCount: rows,
      separatorBuilder: (_, _) => const SizedBox(height: 12),
      itemBuilder: row,
    );
    return onRefresh == null
        ? list
        : RefreshIndicator(onRefresh: onRefresh!, child: list);
  }
}
