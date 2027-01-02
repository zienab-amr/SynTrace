import 'package:syntrace/shared/widgets/web_icon.dart';
import 'package:material_ui/material_ui.dart';
import 'package:syntrace/core/theme/app_theme_extension.dart';
import 'package:syntrace/shared/widgets/design_system/app_status_badge.dart';

import '../../data/models/project_api_model.dart';

class ProjectCard extends StatelessWidget {
  final ProjectApiModel project;
  final VoidCallback? onTap;

  const ProjectCard({super.key, required this.project, this.onTap});

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final theme = Theme.of(context);
    final description = project.description?.trim() ?? '';
    final tone = switch (project.status) {
      ProjectApiStatus.inProgress => AppStatusTone.info,
      ProjectApiStatus.completed => AppStatusTone.success,
      ProjectApiStatus.onHold => AppStatusTone.warning,
      ProjectApiStatus.cancelled => AppStatusTone.error,
      _ => AppStatusTone.neutral,
    };
    return Card(
      color: colors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: colors.borderStrong),
      ),
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: colors.selected,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: WebIcon(
                      Icons.folder_outlined,
                      color: theme.colorScheme.primary,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      project.name,
                      style: theme.textTheme.titleMedium,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  if (onTap != null)
                    Icon(
                      Icons.chevron_right_rounded,
                      color: colors.textSecondary,
                    ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                description.isEmpty ? 'No description provided.' : description,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colors.textSecondary,
                  height: 1.45,
                ),
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  AppStatusBadge(
                    label: project.status?.label ?? 'Status unavailable',
                    tone: tone,
                  ),
                  AppStatusBadge(
                    label: project.hasJiraProject
                        ? 'Jira linked'
                        : 'Jira not linked',
                    tone: project.hasJiraProject
                        ? AppStatusTone.info
                        : AppStatusTone.neutral,
                    icon: project.hasJiraProject
                        ? Icons.link_rounded
                        : Icons.link_off_rounded,
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
