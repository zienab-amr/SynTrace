import 'dart:math' as math;
import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';
import 'package:syntrace/core/router/routes.dart';
import 'package:syntrace/core/theme/app_colors.dart';
import 'package:syntrace/core/theme/app_theme_extension.dart';
import '../../data/models/dashboard_statistics.dart';

class DashboardTaskPanel extends StatelessWidget {
  final DashboardMetric? metric;
  final bool allowed, ownOnly;
  const DashboardTaskPanel({
    super.key,
    required this.metric,
    required this.allowed,
    required this.ownOnly,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final available =
        allowed && (metric?.state == 'available' || metric?.state == 'partial');
    final rows =
        (available ? metric?.group('byStatus')?.entries.toList() : null) ?? [];
    rows.sort((a, b) => b.value.compareTo(a.value));
    final shown = rows.take(6).toList();
    final maxCount = rows.fold<int>(1, (m, e) => math.max(m, e.value));
    return Container(
      padding: const EdgeInsets.all(15),
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: colors.borderStrong),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'EXECUTION',
            style: context.appText.labelSmall?.copyWith(
              color: colors.textSecondary,
              letterSpacing: .8,
              fontSize: 10,
            ),
          ),
          Row(
            children: [
              Expanded(
                child: Text(
                  'Task status',
                  style: context.appText.titleMedium?.copyWith(
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              if (allowed)
                TextButton(
                  onPressed: () => context.go(AppRoutes.tasks),
                  child: const Text('Tasks →'),
                ),
            ],
          ),
          Text(
            ownOnly ? 'Your assigned work' : 'Tasks by status',
            style: context.appText.bodySmall,
          ),
          const SizedBox(height: 14),
          if (!available)
            Text(
              allowed
                  ? 'Task statistics unavailable.'
                  : 'Task access is restricted.',
              style: context.appText.bodyMedium,
            )
          else ...[
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final (label, key) in [
                  ('Total', 'total'),
                  ('Bugs', 'bugs'),
                  ('Overdue', 'overdue'),
                ])
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          label,
                          style: context.appText.bodySmall?.copyWith(
                            color: colors.textSecondary,
                          ),
                        ),
                        Text(
                          metric?.count(key)?.toString() ?? '—',
                          style: context.appText.titleLarge?.copyWith(
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            if (shown.isEmpty)
              Text('No tasks by status.', style: context.appText.bodySmall)
            else
              LayoutBuilder(
                builder: (context, constraints) {
                  // Bars use ratios of the authoritative count and adapt to available width.
                  final barHeight = (constraints.maxWidth * .36).clamp(
                    64.0,
                    110.0,
                  );
                  return Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      for (final row in shown)
                        Expanded(
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 3),
                            child: Column(
                              children: [
                                SizedBox(
                                  height: barHeight + 22,
                                  child: Column(
                                    mainAxisAlignment: MainAxisAlignment.end,
                                    children: [
                                      Text(
                                        '${row.value}',
                                        style: context.appText.labelSmall
                                            ?.copyWith(
                                              fontWeight: FontWeight.w700,
                                            ),
                                      ),
                                      Container(
                                        height:
                                            barHeight * row.value / maxCount,
                                        width:
                                            (constraints.maxWidth /
                                                    shown.length *
                                                    .57)
                                                .clamp(8.0, 46.0),
                                        decoration: BoxDecoration(
                                          borderRadius:
                                              const BorderRadius.vertical(
                                                top: Radius.circular(7),
                                              ),
                                          gradient: const LinearGradient(
                                            begin: Alignment.topCenter,
                                            end: Alignment.bottomCenter,
                                            colors: [
                                              AppColors.brandMint,
                                              Color(0xFF158AC9),
                                            ],
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  row.key,
                                  textAlign: TextAlign.center,
                                  style: context.appText.bodySmall?.copyWith(
                                    fontSize: 10,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                    ],
                  );
                },
              ),
            if (rows.length > shown.length)
              Text('Six largest statuses', style: context.appText.bodySmall),
          ],
        ],
      ),
    );
  }
}
