import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:syntrace/core/permissions/permission_route_policy.dart';
import 'package:syntrace/core/permissions/permission_runtime.dart';
import 'package:syntrace/core/router/routes.dart';
import 'package:syntrace/core/theme/app_colors.dart';
import 'package:syntrace/core/theme/app_icons.dart';
import 'package:syntrace/core/theme/app_theme_extension.dart';
import 'package:syntrace/features/projects/data/models/project_api_model.dart';
import 'package:syntrace/features/projects/data/knowledge/project_knowledge_policy.dart';

import '../../data/models/dashboard_models.dart';
import '../../data/models/dashboard_statistics.dart';
import 'dashboard_statistics_panel.dart';
import 'dashboard_supplementary_panels.dart';
import 'package:syntrace/core/cache/cache_session.dart';
import 'package:syntrace/core/cache/cache_authorization_fence.dart';

/// Web dashboard palette/layout constants; no fabricated metric values.
class OverviewTokens {
  static const double gap = 16;
  static const double radius = 14;
  static const double shortcutRadius = 12;
  static const navy = Color(0xFF7FA8DC);
  static const teal = Color(0xFF20B8C1);
  static const amber = Color(0xFFF0AD55);
  static const rose = Color(0xFFEF7180);
  static const neutral = Color(0xFF8798AD);
  static const archived = Color(0xFFB7C2D0);
  static const unknown = Color(0xFFD8DFE8);
}

class OverviewHealth {
  static const order = [
    ProjectApiStatus.inProgress,
    ProjectApiStatus.notStarted,
    ProjectApiStatus.onHold,
    ProjectApiStatus.completed,
    ProjectApiStatus.cancelled,
    ProjectApiStatus.archived,
    ProjectApiStatus.unknown,
  ];
  static Map<ProjectApiStatus, int>? count(List<ProjectApiModel>? projects) {
    if (projects == null) return null;
    final counts = {for (final status in order) status: 0};
    for (final project in projects) {
      final status = project.status ?? ProjectApiStatus.unknown;
      counts[status] = counts[status]! + 1;
    }
    return counts;
  }

  static Color color(ProjectApiStatus status) => switch (status) {
    ProjectApiStatus.inProgress => AppColors.brandBlue,
    ProjectApiStatus.notStarted => OverviewTokens.neutral,
    ProjectApiStatus.onHold => OverviewTokens.amber,
    ProjectApiStatus.completed => AppColors.brandMint,
    ProjectApiStatus.cancelled => OverviewTokens.rose,
    ProjectApiStatus.archived => OverviewTokens.archived,
    ProjectApiStatus.unknown => OverviewTokens.unknown,
  };
}

class WebDashboardOverview extends StatelessWidget {
  final DashboardData? data;
  final bool refreshing;
  final bool Function(String) allows;
  const WebDashboardOverview({
    super.key,
    required this.data,
    required this.allows,
    this.refreshing = false,
  });

  @override
  Widget build(BuildContext context) {
    final canProjects = allows('Projects.Read');
    final canTeam = allows('Employees.Read');
    final canClients = allows('Clients.Read');
    final canKnowledge = ['Documentation', 'Requirements', 'Meetings'].any(
      (kind) => allows('$kind.ReadPending') || allows('$kind.ReadApproved'),
    );
    final permissions = PermissionRuntime.instance.cubit.state;
    final canLibrary = ProjectKnowledgePolicy.canOpenLibrary(
      allows,
      permissions.isCompanyManager,
    );
    final statistics = data?.counts.statistics;
    final projectMetric = statistics?.metric('projects');
    final clientMetric = statistics?.metric('clients');
    final employeeMetric = statistics?.metric('employees');
    final metrics = <_Metric>[
      _Metric(
        'ACCESSIBLE PROJECTS',
        canProjects ? data?.totalProjects : null,
        !canProjects
            ? 'Restricted'
            : projectMetric?.label ?? 'Saved project snapshot',
        AppIcons.projects,
        AppColors.brandBlue,
      ),
      _Metric(
        'CLIENTS',
        canClients ? data?.counts.clients : null,
        !canClients
            ? 'Restricted'
            : clientMetric != null && clientMetric.state != 'available'
            ? clientMetric.label
            : data?.counts.clientsUnavailable == true
            ? 'Unavailable'
            : data?.counts.activeClients != null
            ? '${data!.counts.activeClients} active'
            : 'Awaiting data',
        AppIcons.clients,
        AppColors.brandMint,
      ),
      _Metric(
        'TEAM MEMBERS',
        canTeam
            ? (statistics == null
                  ? data?.teamMembersCount
                  : employeeMetric?.count('total'))
            : null,
        !canTeam
            ? 'Restricted'
            : employeeMetric?.label ?? 'Saved workspace members',
        AppIcons.employees,
        OverviewTokens.navy,
      ),
      _Metric(
        'KNOWLEDGE SOURCES',
        canKnowledge ? data?.counts.knowledge : null,
        !canKnowledge
            ? 'Restricted'
            : data?.counts.knowledgeUnavailable == true
            ? 'Unavailable'
            : data?.counts.knowledgeLimited == true
            ? 'Bounded snapshot'
            : 'Available records',
        AppIcons.graph,
        OverviewTokens.teal,
        limited: canKnowledge && data?.counts.knowledgeLimited == true,
      ),
    ];
    final maxCount = metrics.fold<int>(
      1,
      (max, item) => math.max(max, item.value ?? 0),
    );
    bool can(String route) => PermissionRoutePolicy.canOpen(route, allows);
    final shortcuts = <_Shortcut>[
      if (canProjects)
        const _Shortcut(
          'Projects',
          'Project portfolio and delivery records',
          'Open projects',
          AppIcons.projects,
          AppColors.brandBlue,
          AppRoutes.projects,
        ),
      if (canLibrary)
        const _Shortcut(
          'Unassigned knowledge',
          'Documents awaiting project assignment',
          'Explore knowledge',
          AppIcons.projects,
          AppColors.brandMint,
          AppRoutes.knowledgeLibrary,
        ),
      if (can(AppRoutes.graph))
        const _Shortcut(
          'Knowledge Graph',
          'Connections across projects and knowledge',
          'Open graph',
          AppIcons.graph,
          OverviewTokens.navy,
          AppRoutes.graph,
        ),
      if (can(AppRoutes.meetings))
        const _Shortcut(
          'Meeting notes',
          'Meeting analysis and extracted evidence',
          'Open meetings',
          AppIcons.meetings,
          OverviewTokens.amber,
          AppRoutes.meetings,
        ),
      if (can(AppRoutes.chat))
        const _Shortcut(
          'Jarvis',
          'Ask questions across your workspace',
          'Start a chat',
          AppIcons.ai,
          OverviewTokens.teal,
          AppRoutes.chat,
        ),
      const _Shortcut(
        'Integrations',
        'Manage Jira and GitHub connections',
        'Manage links',
        AppIcons.integrations,
        OverviewTokens.navy,
        '/settings?tab=integrations',
      ),
    ];
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final columns = width >= 730
            ? 4
            : width >= 270
            ? 2
            : 1;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _AdaptiveWrap(
              columns: columns,
              gap: width < 600 ? 8 : OverviewTokens.gap,
              children: [
                for (var i = 0; i < metrics.length; i++)
                  _MetricCard(metric: metrics[i], index: i, maxCount: maxCount),
              ],
            ),
            SizedBox(height: width < 600 ? 10 : 16),
            if (width >= 820)
              IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(
                      flex: 3,
                      child: _Footprint(metrics: metrics, maxCount: maxCount),
                    ),
                    const SizedBox(width: OverviewTokens.gap),
                    Expanded(
                      flex: 2,
                      child: _Health(
                        projects: canProjects ? data?.projects : null,
                        metric: canProjects ? projectMetric : null,
                        restricted: !canProjects,
                      ),
                    ),
                  ],
                ),
              )
            else ...[
              _Footprint(metrics: metrics, maxCount: maxCount),
              const SizedBox(height: OverviewTokens.gap),
              _Health(
                projects: canProjects ? data?.projects : null,
                metric: canProjects ? projectMetric : null,
                restricted: !canProjects,
              ),
            ],
            SizedBox(height: width < 600 ? 12 : 18),
            if (statistics != null) ...[
              DashboardStatisticsPanel(statistics: statistics),
              const SizedBox(height: OverviewTokens.gap),
            ],
            DashboardSupplementaryPanels(
              key: ValueKey((
                CacheSession.instance.generation,
                CacheAuthorizationFence.instance.epoch,
              )),
              refreshing: refreshing,
            ),
            SizedBox(height: width < 600 ? 12 : 20),
            Text(
              'QUICK ACCESS',
              style: context.appText.labelSmall?.copyWith(
                color: context.appColors.textSecondary,
                letterSpacing: 1,
                fontSize: 10,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              'Workspace shortcuts',
              style: context.appText.titleMedium?.copyWith(
                fontSize: 16,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 9),
            _AdaptiveWrap(
              columns: width >= 900
                  ? 3
                  : width >= 340
                  ? 2
                  : 1,
              gap: 9,
              children: [
                for (final item in shortcuts) _ShortcutCard(item: item),
              ],
            ),
          ],
        );
      },
    );
  }
}

class _AdaptiveWrap extends StatelessWidget {
  final int columns;
  final double gap;
  final List<Widget> children;
  const _AdaptiveWrap({
    required this.columns,
    required this.gap,
    required this.children,
  });
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final width = (constraints.maxWidth - gap * (columns - 1)) / columns;
      if (constraints.maxWidth < 730) {
        return Wrap(
          spacing: gap,
          runSpacing: gap,
          children: [
            for (final child in children) SizedBox(width: width, child: child),
          ],
        );
      }
      // A small, bounded number of cards: align each desktop row's height
      // without fixed heights that would clip translated or scaled text.
      return Column(
        children: [
          for (var start = 0; start < children.length; start += columns) ...[
            if (start > 0) SizedBox(height: gap),
            IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (var i = 0; i < columns; i++) ...[
                    if (i > 0) SizedBox(width: gap),
                    Expanded(
                      child: start + i < children.length
                          ? children[start + i]
                          : const SizedBox.shrink(),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ],
      );
    },
  );
}

class _Metric {
  final String label, caption;
  final int? value;
  final IconData icon;
  final Color color;
  final bool limited;
  const _Metric(
    this.label,
    this.value,
    this.caption,
    this.icon,
    this.color, {
    this.limited = false,
  });
  String get displayValue =>
      value == null ? '—' : '$value${limited ? '+' : ''}';
  double fraction(int maxCount) => value == null || value == 0
      ? 0
      : (value! / maxCount).clamp(.07, 1.0).toDouble();
}

class _Panel extends StatelessWidget {
  final Widget child;
  final bool gradient;
  final double radius;
  final EdgeInsets padding;
  const _Panel({
    required this.child,
    this.gradient = false,
    this.radius = OverviewTokens.radius,
    this.padding = const EdgeInsets.symmetric(horizontal: 20, vertical: 18),
  });
  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    return Container(
      padding: padding,
      decoration: BoxDecoration(
        color: colors.surface,
        gradient: gradient
            ? LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  colors.surface,
                  Color.lerp(colors.surface, colors.surfaceMuted, .68)!,
                ],
              )
            : null,
        border: Border.all(color: colors.borderStrong),
        borderRadius: BorderRadius.circular(radius),
      ),
      child: child,
    );
  }
}

class _MetricCard extends StatelessWidget {
  final _Metric metric;
  final int index, maxCount;
  const _MetricCard({
    required this.metric,
    required this.index,
    required this.maxCount,
  });
  @override
  Widget build(BuildContext context) {
    final compact = MediaQuery.sizeOf(context).width <= 760;
    return _Panel(
      gradient: true,
      padding: compact
          ? const EdgeInsets.all(9)
          : const EdgeInsets.fromLTRB(18, 16, 18, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              _ToneIcon(icon: metric.icon, color: metric.color),
              const Spacer(),
              Text(
                '0${index + 1}',
                style: context.appText.labelSmall?.copyWith(
                  color: context.appColors.textSecondary,
                  fontSize: 10,
                ),
              ),
            ],
          ),
          SizedBox(height: compact ? 5 : 9),
          Text(
            metric.label,
            maxLines: 2,
            style: context.appText.labelSmall?.copyWith(
              fontSize: compact ? 10 : 11,
              fontWeight: FontWeight.w600,
              letterSpacing: .45,
              color: context.appColors.textSecondary,
            ),
          ),
          Text(
            metric.displayValue,
            style: context.appText.headlineSmall?.copyWith(
              fontSize: compact ? 25 : 32,
              fontWeight: FontWeight.w800,
              letterSpacing: -.8,
            ),
          ),
          Text(
            metric.caption,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: context.appText.bodySmall?.copyWith(
              fontSize: compact ? 11 : 12,
              color: context.appColors.textSecondary,
            ),
          ),
          SizedBox(height: compact ? 7 : 12),
          _Track(
            value: metric.fraction(maxCount),
            color: metric.color,
            height: 3,
          ),
        ],
      ),
    );
  }
}

class _ToneIcon extends StatelessWidget {
  final IconData icon;
  final Color color;
  const _ToneIcon({required this.icon, required this.color});
  @override
  Widget build(BuildContext context) => Container(
    width: MediaQuery.sizeOf(context).width <= 760 ? 32 : 38,
    height: MediaQuery.sizeOf(context).width <= 760 ? 32 : 38,
    decoration: BoxDecoration(
      color: Color.lerp(context.appColors.surface, color, .12),
      border: Border.all(color: color.withValues(alpha: .28)),
      borderRadius: BorderRadius.circular(10),
    ),
    child: Icon(
      icon,
      size: 18,
      color: context.isDarkMode
          ? color
          : Color.lerp(color, context.appColors.textPrimary, .35),
    ),
  );
}

class _Track extends StatelessWidget {
  final double value, height;
  final Color color;
  const _Track({required this.value, required this.color, this.height = 7});
  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(99),
    child: SizedBox(
      height: height,
      child: ColoredBox(
        color: context.appColors.surfaceElevated,
        child: Align(
          alignment: Alignment.centerLeft,
          child: FractionallySizedBox(
            widthFactor: value,
            heightFactor: 1,
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: [Color.lerp(color, Colors.white, .35)!, color],
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

class _Footprint extends StatelessWidget {
  final List<_Metric> metrics;
  final int maxCount;
  const _Footprint({required this.metrics, required this.maxCount});
  @override
  Widget build(BuildContext context) => _Panel(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const _PanelHeading(
          eyebrow: 'LIVE WORKSPACE SNAPSHOT',
          title: 'Workspace footprint',
          subtitle: 'Accessible records in your workspace',
        ),
        const SizedBox(height: 12),
        for (final metric in metrics)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 5),
            child: Row(
              children: [
                Expanded(
                  flex: 3,
                  child: Row(
                    children: [
                      Icon(
                        metric.icon,
                        size: 14,
                        color: context.appColors.textSecondary,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          metric.label,
                          style: context.appText.bodySmall?.copyWith(
                            fontSize: 11,
                            color: context.appColors.textSecondary,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  flex: 7,
                  child: _Track(
                    value: metric.value == null ? 0 : metric.value! / maxCount,
                    color: metric.color,
                  ),
                ),
                const SizedBox(width: 8),
                SizedBox(
                  width: 32,
                  child: Text(
                    metric.displayValue,
                    textAlign: TextAlign.right,
                    style: context.appText.bodySmall?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
          ),
        const Divider(height: 20),
        Text(
          '— indicates restricted or unavailable data, not zero.',
          style: context.appText.bodySmall?.copyWith(
            fontSize: 10,
            color: context.appColors.textSecondary,
          ),
        ),
      ],
    ),
  );
}

class _PanelHeading extends StatelessWidget {
  final String eyebrow, title, subtitle;
  const _PanelHeading({
    required this.eyebrow,
    required this.title,
    required this.subtitle,
  });
  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        eyebrow,
        style: context.appText.labelSmall?.copyWith(
          fontSize: 9,
          letterSpacing: .8,
          color: context.appColors.textSecondary,
        ),
      ),
      const SizedBox(height: 3),
      Text(
        title,
        style: context.appText.titleSmall?.copyWith(
          fontWeight: FontWeight.w700,
          fontSize: 17,
        ),
      ),
      const SizedBox(height: 3),
      Text(
        subtitle,
        style: context.appText.bodySmall?.copyWith(
          fontSize: 11,
          color: context.appColors.textSecondary,
        ),
      ),
    ],
  );
}

class _Health extends StatelessWidget {
  final List<ProjectApiModel>? projects;
  final bool restricted;
  final DashboardMetric? metric;
  const _Health({
    required this.projects,
    required this.restricted,
    this.metric,
  });
  @override
  Widget build(BuildContext context) {
    final current = metric;
    final Map<ProjectApiStatus, int>? counts;
    if (current == null) {
      counts = OverviewHealth.count(projects);
    } else {
      const keys = {
        ProjectApiStatus.inProgress: 'active',
        ProjectApiStatus.notStarted: 'notStarted',
        ProjectApiStatus.onHold: 'onHold',
        ProjectApiStatus.completed: 'completed',
        ProjectApiStatus.cancelled: 'cancelled',
        ProjectApiStatus.archived: 'archived',
      };
      final total = current.count('total');
      final values = {
        for (final entry in keys.entries) entry.key: current.count(entry.value),
      };
      if (total == null || values.values.any((v) => v == null)) {
        counts = null;
      } else {
        final known = values.values.fold<int>(0, (sum, value) => sum + value!);
        counts = known > total
            ? null
            : {
                for (final entry in values.entries) entry.key: entry.value!,
                ProjectApiStatus.unknown: total - known,
              };
      }
    }
    final total = current == null ? projects?.length : current.count('total');
    return _Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const _PanelHeading(
            eyebrow: 'DELIVERY STATUS',
            title: 'Project health',
            subtitle: 'Distribution by project lifecycle',
          ),
          const SizedBox(height: 14),
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              SizedBox.square(
                dimension: 104,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    Positioned.fill(
                      child: CustomPaint(
                        painter: _Donut(
                          counts: counts,
                          track: context.appColors.borderStrong,
                        ),
                      ),
                    ),
                    Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          total?.toString() ?? '—',
                          style: context.appText.titleLarge?.copyWith(
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        Text(
                          'Projects',
                          style: context.appText.bodySmall?.copyWith(
                            fontSize: 10,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 13),
              Expanded(
                child: counts == null || total == 0
                    ? Text(
                        restricted
                            ? 'Project access is restricted.'
                            : total == 0
                            ? 'No accessible projects yet.'
                            : 'Project status is unavailable.',
                        style: context.appText.bodySmall,
                      )
                    : Column(
                        children: [
                          for (final status in OverviewHealth.order.where(
                            (status) => (counts?[status] ?? 0) > 0,
                          ))
                            Padding(
                              padding: const EdgeInsets.symmetric(vertical: 3),
                              child: Row(
                                children: [
                                  Container(
                                    width: 7,
                                    height: 7,
                                    decoration: BoxDecoration(
                                      color: OverviewHealth.color(status),
                                      shape: BoxShape.circle,
                                    ),
                                  ),
                                  const SizedBox(width: 6),
                                  Expanded(
                                    child: Text(
                                      status == ProjectApiStatus.unknown
                                          ? 'Status not reported'
                                          : status.label,
                                      style: context.appText.bodySmall
                                          ?.copyWith(fontSize: 10),
                                    ),
                                  ),
                                  Text(
                                    '${counts[status]}',
                                    style: context.appText.bodySmall?.copyWith(
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                        ],
                      ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _Donut extends CustomPainter {
  final Map<ProjectApiStatus, int>? counts;
  final Color track;
  const _Donut({required this.counts, required this.track});
  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final arc = rect.deflate(6);
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 11
      ..color = track;
    canvas.drawArc(arc, 0, 2 * math.pi, false, paint);
    final values = counts;
    if (values == null) return;
    final total = values.values.fold<int>(0, (sum, value) => sum + value);
    if (total == 0) return;
    var angle = -math.pi / 2;
    for (final status in OverviewHealth.order) {
      final sweep = 2 * math.pi * values[status]! / total;
      if (sweep > 0) {
        canvas.drawArc(
          arc,
          angle,
          sweep,
          false,
          paint..color = OverviewHealth.color(status),
        );
      }
      angle += sweep;
    }
  }

  @override
  bool shouldRepaint(covariant _Donut oldDelegate) =>
      oldDelegate.track != track ||
      OverviewHealth.order.any((s) => oldDelegate.counts?[s] != counts?[s]);
}

class _Shortcut {
  final String title, description, action, route;
  final IconData icon;
  final Color color;
  const _Shortcut(
    this.title,
    this.description,
    this.action,
    this.icon,
    this.color,
    this.route,
  );
}

class _ShortcutCard extends StatelessWidget {
  final _Shortcut item;
  const _ShortcutCard({required this.item});
  @override
  Widget build(BuildContext context) => _Panel(
    radius: OverviewTokens.shortcutRadius,
    padding: const EdgeInsets.all(15),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _ToneIcon(icon: item.icon, color: item.color),
        const SizedBox(width: 9),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                item.title,
                style: context.appText.titleSmall?.copyWith(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 3),
              Text(
                item.description,
                style: context.appText.bodySmall?.copyWith(
                  fontSize: 12,
                  color: context.appColors.textSecondary,
                ),
              ),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton(
                  onPressed: () => context.go(item.route),
                  style: TextButton.styleFrom(
                    padding: EdgeInsets.zero,
                    minimumSize: const Size(48, 44),
                    alignment: Alignment.centerLeft,
                  ),
                  child: Text(
                    '${item.action} →',
                    style: context.appText.labelMedium?.copyWith(
                      fontSize: 11,
                      color: Theme.of(context).colorScheme.primary,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    ),
  );
}
