import 'package:material_ui/material_ui.dart';
import 'package:syntrace/core/theme/app_theme_extension.dart';
import '../../data/models/dashboard_statistics.dart';

class DashboardStatisticsPanel extends StatelessWidget {
  final DashboardStatistics statistics;
  const DashboardStatisticsPanel({super.key, required this.statistics});

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final entries = <(String, String, String, String)>[
      ('Tasks', 'tasks', 'total', 'Jira work items'),
      ('My tasks', 'myTasks', 'total', 'Assigned work items'),
      ('Bugs', 'tasks', 'bugs', 'Reported Jira bugs'),
      ('Overdue', 'tasks', 'overdue', 'Overdue work items'),
      ('Sprints', 'sprints', 'total', 'Visible sprints'),
      ('Active sprints', 'sprints', 'active', 'Active visible sprints'),
      ('Repositories', 'gitHub', 'repositories', 'GitHub repositories'),
      ('Pull requests', 'gitHub', 'pullRequests', 'Synced pull requests'),
      ('Commits', 'gitHub', 'commits', 'Synced commits'),
    ];
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: colors.surface,
        border: Border.all(color: colors.border),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Delivery & activity', style: context.appText.titleMedium),
          const SizedBox(height: 12),
          LayoutBuilder(
            builder: (context, constraints) {
              final columns = constraints.maxWidth >= 700
                  ? 3
                  : constraints.maxWidth >= 320
                  ? 2
                  : 1;
              final width =
                  (constraints.maxWidth - 12 * (columns - 1)) / columns;
              return Wrap(
                spacing: 12,
                runSpacing: 12,
                children: [
                  for (final (title, group, key, subtitle) in entries)
                    SizedBox(
                      width: width,
                      child: _MetricTile(
                        title: title,
                        subtitle: subtitle,
                        metric: statistics.metric(group),
                        countKey: key,
                      ),
                    ),
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}

class _MetricTile extends StatelessWidget {
  final String title, subtitle, countKey;
  final DashboardMetric metric;
  const _MetricTile({
    required this.title,
    required this.subtitle,
    required this.metric,
    required this.countKey,
  });
  @override
  Widget build(BuildContext context) {
    final value = metric.count(countKey);
    final status = metric.state == 'available' && value == null
        ? 'Unavailable'
        : metric.label;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: context.appText.labelMedium),
        Text(value?.toString() ?? '—', style: context.appText.headlineSmall),
        Text(
          status == 'Available' ? subtitle : status,
          style: context.appText.bodySmall,
        ),
      ],
    );
  }
}
