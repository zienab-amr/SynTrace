import 'package:syntrace/shared/widgets/design_system/workspace_motion.dart';
import 'package:syntrace/shared/widgets/web_icon.dart';
import 'package:material_ui/material_ui.dart';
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
        if (_table(context, bounds)) {
          return WorkspaceHover(
            child: Material(
              color: colors.surface,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(11),
                side: BorderSide(color: colors.borderStrong),
              ),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: onTap,
                child: _TaskColumns([
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(task.title, maxLines: 3, overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleSmall),
                      const SizedBox(height: 4),
                      Wrap(spacing: 7, runSpacing: 3, children: [
                        Text(task.key ?? 'Issue', style: theme.textTheme.bodySmall),
                        if (type != null && type.isNotEmpty)
                          Text(type, style: theme.textTheme.bodySmall),
                      ]),
                    ],
                  ),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(assignee.isEmpty ? 'Name unavailable' : assignee,
                          style: theme.textTheme.bodyMedium),
                      for (final project in task.projectNames)
                        Text(project, style: theme.textTheme.bodySmall),
                    ],
                  ),
                  AppStatusBadge(
                    label: task.priority.trim().isEmpty
                        ? 'Priority unavailable' : task.priority,
                    tone: _priorityTone,
                  ),
                  AppStatusBadge(
                    label: task.status.trim().isEmpty
                        ? 'Status unavailable' : task.status,
                    tone: _statusTone,
                  ),
                  if (onTap != null)
                    WebIcon(Icons.chevron_right_rounded,
                        size: 18, color: colors.textSecondary)
                  else
                    const SizedBox.shrink(),
                ]),
              ),
            ),
          );
        }
        return Card(
          margin: EdgeInsets.zero,
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.all(13),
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
                  const Divider(height: 22),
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

bool _table(BuildContext context, BoxConstraints bounds) =>
    bounds.maxWidth >= 660 && MediaQuery.textScalerOf(context).scale(14) <= 18;

class TaskColumnHeader extends StatelessWidget {
  const TaskColumnHeader({super.key});

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, bounds) => _table(context, bounds)
        ? DefaultTextStyle(
            style: TextStyle(
              fontSize: 10, fontWeight: FontWeight.w700, letterSpacing: .85,
              color: context.appColors.textSecondary,
            ),
            child: const _TaskColumns([
              Text('ISSUE'), Text('ASSIGNEE / PROJECT'),
              Text('PRIORITY'), Text('STATUS'), SizedBox.shrink(),
            ]),
          )
        : const SizedBox.shrink(),
  );
}

class _TaskColumns extends StatelessWidget {
  const _TaskColumns(this.cells);
  final List<Widget> cells;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
    child: Row(
      children: [
        for (final (index, flex) in const [7, 5, 4, 4].indexed)
          Expanded(
            flex: flex,
            child: Padding(
              padding: const EdgeInsets.only(right: 10),
              child: Align(alignment: Alignment.centerLeft, child: cells[index]),
            ),
          ),
        SizedBox(width: 20, child: cells.last),
      ],
    ),
  );
}
