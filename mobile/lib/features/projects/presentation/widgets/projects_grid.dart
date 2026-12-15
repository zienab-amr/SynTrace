import 'package:flutter/material.dart';
import '../../data/models/project_api_model.dart';
import 'project_card.dart';

class ProjectsGrid extends StatelessWidget {
  final List<ProjectApiModel> projects;
  final void Function(ProjectApiModel project)? onProjectTap;
  final Future<void> Function()? onRefresh;

  const ProjectsGrid({
    super.key,
    required this.projects,
    this.onProjectTap,
    this.onRefresh,
  });

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final usable =
          constraints.maxWidth /
          MediaQuery.textScalerOf(context).scale(1).clamp(1.0, 1.6);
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

      final list = ListView.separated(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.symmetric(vertical: 8),
        itemCount: rows,
        separatorBuilder: (_, _) => const SizedBox(height: 12),
        itemBuilder: (context, index) => columns == 1
            ? card(index)
            : Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (var column = 0; column < columns; column++) ...[
                    if (column > 0) const SizedBox(width: 12),
                    Expanded(child: card(index * columns + column)),
                  ],
                ],
              ),
      );
      return onRefresh == null
          ? list
          : RefreshIndicator(onRefresh: onRefresh!, child: list);
    },
  );
}
