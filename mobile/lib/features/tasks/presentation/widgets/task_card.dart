import 'package:syntrace/shared/widgets/design_system/workspace_record_row.dart';
import 'package:syntrace/shared/widgets/web_icon.dart';
import 'package:flutter/material.dart';
import 'package:syntrace/core/theme/app_theme_extension.dart';
import 'package:syntrace/features/tasks/data/models/task_model.dart';
import 'package:syntrace/shared/widgets/design_system/app_status_badge.dart';

class TaskCard extends StatelessWidget {
  final TaskModel task;
  final VoidCallback? onTap;
  const TaskCard({super.key, required this.task, this.onTap});

  AppStatusTone get _statusTone =>
      switch (task.status.trim().toLowerCase().replaceAll(' ', '_')) {
        'done' => AppStatusTone.success,
        'in_progress' => AppStatusTone.info,
        'blocked' => AppStatusTone.error,
        _ => AppStatusTone.neutral,
      };

  AppStatusTone get _priorityTone =>
      switch (task.priority.trim().toLowerCase()) {
        'critical' || 'highest' => AppStatusTone.error,
        'high' => AppStatusTone.warning,
        'medium' => AppStatusTone.info,
        _ => AppStatusTone.neutral,
      };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = context.appColors;
    final assignee = task.assigneeName.trim();
    final type = task.issueType?.trim();
    return LayoutBuilder(
      builder: (context, bounds) {
        if (bounds.maxWidth >= 560 && MediaQuery.sizeOf(context).width > 760) {
          return WorkspaceRecordRow(
            title: task.title,
            subtitle: task.key ?? '',
            icon: Icons.task_alt_outlined,
            status: AppStatusBadge(
              label: task.status.isEmpty ? 'Status unavailable' : task.status,
              tone: _statusTone,
            ),
            metadata: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                AppStatusBadge(
                  label: task.priority.isEmpty
                      ? 'Priority unavailable'
                      : task.priority,
                  tone: _priorityTone,
                ),
                const SizedBox(height: 4),
                Text(
                  assignee.isEmpty ? 'Name unavailable' : assignee,
                  style: theme.textTheme.bodySmall,
                ),
                if (type != null && type.isNotEmpty)
                  Text(type, style: theme.textTheme.bodySmall),
                for (final project in task.projectNames)
                  Text(project, style: theme.textTheme.bodySmall),
              ],
            ),
            onTap: onTap,
          );
        }
        return Card(
          margin: EdgeInsets.zero,
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      WebIcon(
                        Icons.task_alt,
                        size: 19,
                        color: theme.colorScheme.primary,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          task.key ?? 'Issue',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.labelLarge?.copyWith(
                            color: colors.textSecondary,
                          ),
                        ),
                      ),
                      if (onTap != null)
                        WebIcon(
                          Icons.chevron_right_rounded,
                          color: colors.textSecondary,
                        ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Text(
                    task.title,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleMedium,
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      AppStatusBadge(
                        label: task.status.trim().isEmpty
                            ? 'Status unavailable'
                            : task.status,
                        tone: _statusTone,
                      ),
                      AppStatusBadge(
                        label: task.priority.trim().isEmpty
                            ? 'Priority unavailable'
                            : task.priority,
                        tone: _priorityTone,
                        icon: Icons.flag_outlined,
                      ),
                      if (type != null && type.isNotEmpty)
                        AppStatusBadge(label: type, showDot: false),
                    ],
                  ),
                  const SizedBox(height: 12),
                  const Divider(),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      WebIcon(
                        Icons.person_outline_rounded,
                        size: 18,
                        color: colors.textSecondary,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          assignee.isEmpty ? 'Name unavailable' : assignee,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: colors.textSecondary,
                          ),
                        ),
                      ),
                    ],
                  ),
                  if (task.projectNames.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        WebIcon(
                          Icons.folder_outlined,
                          size: 18,
                          color: colors.textSecondary,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            task.projectNames.join(', '),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colors.textSecondary,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
