import 'workspace_motion.dart';
import 'package:material_ui/material_ui.dart';
import 'package:syntrace/core/theme/app_theme_extension.dart';

/// A shared directory shell. Content and actions remain supplied by each feature.
class WorkspaceDirectory extends StatelessWidget {
  const WorkspaceDirectory({
    super.key,
    required this.title,
    required this.child,
    this.subtitle,
    this.trailing,
  });
  final String title;
  final String? subtitle;
  final Widget child;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    return LayoutBuilder(
      builder: (context, outer) {
        // On phones the list itself is the directory; avoid a second clipped frame.
        if (outer.maxWidth < 560 || outer.maxHeight < 120) return child;
        return Material(
          color: colors.surface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
            side: BorderSide(color: colors.borderStrong),
          ),
          clipBehavior: Clip.antiAlias,
          child: LayoutBuilder(
            builder: (context, constraints) {
              if (constraints.maxHeight < 120) return child;
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 12,
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                title,
                                style: context.appText.titleMedium?.copyWith(
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              if (subtitle != null) ...[
                                const SizedBox(height: 4),
                                Text(
                                  subtitle!,
                                  style: context.appText.bodySmall?.copyWith(
                                    color: colors.textSecondary,
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                        if (trailing != null) ...[
                          const SizedBox(width: 8),
                          trailing!,
                        ],
                      ],
                    ),
                  ),
                  const Divider(height: 1),
                  Expanded(child: child),
                ],
              );
            },
          ),
        );
      },
    );
  }
}

/// Metrics derived only from authorized feature state. Missing counts stay unknown.
class WorkspaceDirectoryMetrics extends StatelessWidget {
  const WorkspaceDirectoryMetrics({super.key, required this.metrics});
  final List<(String, int?)> metrics;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final columns =
          constraints.maxWidth >= 580 &&
              MediaQuery.textScalerOf(context).scale(14) <= 18
          ? 4
          : constraints.maxWidth >= 230
          ? 2
          : 1;
      const captions = {
        'All projects': 'Accessible portfolio', 'In progress': 'Active delivery',
        'Completed': 'Delivered projects', 'On hold': 'Paused work',
        'All clients': 'Company directory', 'Active': 'Current relationships',
        'Archived': 'Inactive records', 'Blocked': 'Restricted relationships',
      };
      final width = (constraints.maxWidth - (columns - 1) * 10) / columns;
      final colors = context.appColors;
      return Wrap(
        spacing: 10,
        runSpacing: 8,
        children: [
          for (final (index, metric) in metrics.indexed)
            WorkspaceArrival(index: index, child: WorkspaceHover(lift: true, child: SizedBox(
              width: width,
              child: Container(
                padding: EdgeInsets.symmetric(
                  horizontal: columns == 4 ? 14 : 10,
                  vertical: columns == 4 ? 13 : 9,
                ),
                decoration: BoxDecoration(
                  color: colors.surface,
                  border: Border.all(color: colors.borderStrong),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: columns < 4 && width >= 130 &&
                    MediaQuery.textScalerOf(context).scale(12) <= 15
                    ? Row(children: [
                        Expanded(flex: 3, child: Text(metric.$1,
                          maxLines: 2, overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600,
                            color: colors.textSecondary))),
                        const SizedBox(width: 5),
                        Flexible(child: FittedBox(fit: BoxFit.scaleDown,
                          child: Text(metric.$2?.toString() ?? '—',
                            style: TextStyle(fontSize: 19, color: colors.textPrimary,
                              fontWeight: FontWeight.w800)))),
                      ])
                    : Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      metric.$1.toUpperCase(),
                      style: context.appText.labelSmall?.copyWith(
                        color: colors.textSecondary,
                        fontWeight: FontWeight.w800,
                        fontSize: 10, letterSpacing: .7,
                      ),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 6),
                    Text(
                      metric.$2?.toString() ?? '—',
                      style: context.appText.headlineSmall?.copyWith(
                        fontSize: 24,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    if (columns == 4 && captions.containsKey(metric.$1)) ...[
                      const SizedBox(height: 5),
                      Text(captions[metric.$1]!, maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 11, color: colors.textSecondary)),
                    ],
                  ],
                ),
              ),
            ))),
        ],
      );
    },
  );
}
