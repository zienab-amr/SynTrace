import 'package:syntrace/shared/widgets/design_system/workspace_motion.dart';
import 'package:syntrace/shared/widgets/web_icon.dart';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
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
import 'dashboard_task_panel.dart';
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
    bool can(String route) => PermissionRoutePolicy.canOpen(route, allows);
    final canTasks = can(AppRoutes.tasks);
    final canAllTasks = canTasks && allows('Tasks.Read');
    final canOwnTasks = canTasks && allows('Tasks.ReadOwn');
    final canGitHub = canProjects && allows('GitHub.ReadActivity');
    _Metric aggregate(
      String label,
      String group,
      String key,
      IconData icon,
      Color color,
      bool allowed,
      String? route, {
      String? caption,
    }) {
      final metric = statistics?.metric(group);
      final value = allowed ? metric?.count(key) : null;
      return _Metric(
        label,
        value,
        !allowed || metric?.state == 'forbidden'
            ? 'Restricted'
            : value == null
            ? 'Unavailable'
            : metric!.state == 'partial'
            ? 'Partial data'
            : caption ?? '',
        icon,
        color,
        route: allowed ? route : null,
      );
    }

    final metrics = <_Metric>[
      if (canProjects && projectMetric?.state != 'forbidden')
        _Metric(
          'Projects',
          canProjects ? data?.totalProjects : null,
          !canProjects
              ? 'Restricted'
              : projectMetric?.state == 'partial'
              ? 'Partial data'
              : '',
          AppIcons.projects,
          AppColors.brandBlue,
          route: canProjects ? AppRoutes.projects : null,
        ),
      if (canTeam && employeeMetric?.state != 'forbidden')
        _Metric(
          'Team members',
          canTeam
              ? (statistics == null
                    ? data?.teamMembersCount
                    : employeeMetric?.count('total'))
              : null,
          !canTeam
              ? 'Restricted'
              : employeeMetric?.state == 'partial'
              ? 'Partial data'
              : '',
          AppIcons.employees,
          AppColors.brandMint,
          route: canTeam ? AppRoutes.employees : null,
        ),
      if (canClients && clientMetric?.state != 'forbidden')
        _Metric(
          'Clients',
          canClients ? data?.counts.clients : null,
          !canClients
              ? 'Restricted'
              : clientMetric != null && clientMetric.state != 'available'
              ? clientMetric.label
              : data?.counts.activeClients != null
              ? '${data!.counts.activeClients} active'
              : data?.counts.clients != null
              ? ''
              : 'Unavailable',
          AppIcons.clients,
          OverviewTokens.navy,
          route: canClients ? '/projects/clients' : null,
        ),
      if (canAllTasks && statistics?.metric('tasks').state != 'forbidden')
        aggregate(
          'Tasks',
          'tasks',
          'total',
          Icons.task_alt_outlined,
          AppColors.brandBlue,
          canAllTasks,
          AppRoutes.tasks,
        ),
      if (canOwnTasks && statistics?.metric('myTasks').state != 'forbidden')
        aggregate(
          'My tasks',
          'myTasks',
          'total',
          Icons.assignment_ind_outlined,
          OverviewTokens.teal,
          canOwnTasks,
          AppRoutes.tasks,
        ),
      if (canAllTasks && statistics?.metric('sprints').state != 'forbidden')
        aggregate(
          'Sprints',
          'sprints',
          'total',
          Icons.calendar_month_outlined,
          OverviewTokens.navy,
          canAllTasks,
          AppRoutes.tasks,
          caption: statistics?.metric('sprints').count('active') == null
              ? null
              : '${statistics!.metric('sprints').count('active')} active',
        ),
      if (canGitHub && statistics?.metric('gitHub').state != 'forbidden')
        aggregate(
          'GitHub repositories',
          'gitHub',
          'repositories',
          AppIcons.integrations,
          AppColors.brandBlue,
          canGitHub,
          AppRoutes.projects,
        ),
      if (canGitHub && statistics?.metric('gitHub').state != 'forbidden')
        aggregate(
          'Commits',
          'gitHub',
          'commits',
          Icons.commit,
          OverviewTokens.teal,
          canGitHub,
          AppRoutes.projects,
        ),
      if (canGitHub && statistics?.metric('gitHub').state != 'forbidden')
        aggregate(
          'Pull requests',
          'gitHub',
          'pullRequests',
          Icons.merge_type,
          OverviewTokens.navy,
          canGitHub,
          AppRoutes.projects,
        ),
      if (canKnowledge)
        _Metric(
          'Knowledge sources',
          canKnowledge ? data?.counts.knowledge : null,
          !canKnowledge
              ? 'Restricted'
              : data?.counts.knowledgeUnavailable == true
              ? 'Unavailable'
              : data?.counts.knowledgeLimited == true
              ? 'More records available'
              : '',
          AppIcons.graph,
          OverviewTokens.teal,
          limited: canKnowledge && data?.counts.knowledgeLimited == true,
          route: canLibrary ? AppRoutes.knowledgeLibrary : null,
        ),
    ];
    final taskMetric = canAllTasks
        ? statistics?.metric('tasks')
        : canOwnTasks
        ? statistics?.metric('myTasks')
        : null;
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
      if ([
        'Jira.Read',
        'Jira.Sync',
        'Jira.ManageCompanyConnection',
        'Jira.ConnectPersonal',
        'GitHub.ReadActivity',
        'GitHub.ManageCompanyConnection',
        'GitHub.ConnectPersonal',
      ].any(allows))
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
        final largeText = MediaQuery.textScalerOf(context).scale(14) > 19;
        final columns = largeText
            ? (width >= 660 ? 2 : 1)
            : width >= 710
            ? 5
            : width >= 560
            ? 4
            : width >= 420
            ? 3
            : width >= 280
            ? 2
            : 1;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _AdaptiveWrap(
              columns: columns,
              gap: width < 600 ? 8 : OverviewTokens.gap,
              children: [
                for (final (i, metric) in metrics.indexed)
                  WorkspaceArrival(
                    index: i,
                    child: WorkspaceHover(
                      lift: metric.route != null,
                      child: _MetricCard(metric: metric),
                    ),
                  ),
              ],
            ),
            SizedBox(height: width < 600 ? 10 : 16),
            _AdaptiveWrap(
              columns: width >= 630 && !largeText ? 2 : 1,
              gap: OverviewTokens.gap,
              alignRows: false,
              children: [
                if (canProjects && projectMetric?.state != 'forbidden')
                  _Health(
                    projects: canProjects ? data?.projects : null,
                    metric: canProjects ? projectMetric : null,
                    restricted: !canProjects,
                  ),
                if (canTasks && taskMetric?.state != 'forbidden')
                  DashboardTaskPanel(
                    metric: taskMetric,
                    allowed: canTasks,
                    ownOnly: !canAllTasks,
                  ),
              ],
            ),
            const SizedBox(height: OverviewTokens.gap),
            DashboardSupplementaryPanels(
              key: ValueKey((
                CacheSession.instance.generation,
                CacheAuthorizationFence.instance.epoch,
              )),
              refreshing: refreshing,
            ),
            if (shortcuts.isNotEmpty) ...[
              SizedBox(height: width < 600 ? 12 : 20),
              Text(
                'Quick access',
                style: context.appText.titleMedium?.copyWith(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 9),
              _AdaptiveWrap(
                columns: largeText ? 1 : width >= 900
                    ? 3
                    : width >= 340
                    ? 2
                    : 1,
                gap: 9,
                children: [
                  for (final item in shortcuts)
                    WorkspaceHover(
                      lift: true,
                      child: _ShortcutCard(item: item),
                    ),
                ],
              ),
            ],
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
  final bool alignRows;
  const _AdaptiveWrap({
    required this.columns,
    required this.gap,
    required this.children,
    this.alignRows = true,
  });
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final width = (constraints.maxWidth - gap * (columns - 1)) / columns;
      if (!alignRows || columns == 1) {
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
  final String? route;
  const _Metric(
    this.label,
    this.value,
    this.caption,
    this.icon,
    this.color, {
    this.limited = false,
    this.route,
  });
  String get displayValue =>
      value == null ? '—' : '$value${limited ? '+' : ''}';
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
  const _MetricCard({required this.metric});

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final metricValue = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          metric.label,
          style: context.appText.labelSmall?.copyWith(
            fontWeight: FontWeight.w700,
            color: colors.textPrimary,
          ),
        ),
        const SizedBox(height: 3),
        Text(
          metric.displayValue,
          style: context.appText.headlineSmall?.copyWith(
            fontSize: 23,
            fontWeight: FontWeight.w700,
            letterSpacing: -.5,
            color: colors.textPrimary,
          ),
        ),
      ],
    );
    final content = _Panel(
      gradient: true,
      padding: const EdgeInsets.all(10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _ToneIcon(icon: metric.icon, color: metric.color),
          const SizedBox(height: 5),
          metricValue,
          if (metric.caption.isNotEmpty || metric.value == null) ...[
            const SizedBox(height: 7),
            Text(
              metric.caption.isEmpty ? 'Unavailable' : metric.caption,
              style: context.appText.bodySmall?.copyWith(
                color: colors.textSecondary,
                fontSize: 11,
              ),
            ),
          ],
        ],
      ),
    );
    return metric.route == null
        ? content
        : Semantics(
            button: true,
            child: Tooltip(
              message: 'Open ${metric.label}',
              child: Material(
                color: Colors.transparent,
                child: InkWell(
                  onTap: () => context.go(metric.route!),
                  borderRadius: BorderRadius.circular(14),
                  child: content,
                ),
              ),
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
    child: WebIcon(
      icon,
      size: 18,
      color: context.isDarkMode
          ? color
          : Color.lerp(color, context.appColors.textPrimary, .35),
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
            eyebrow: 'DELIVERY',
            title: 'Project portfolio',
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
                      child: RepaintBoundary(
                        child: PortfolioRing(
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
          if (counts != null && total != null && total > 0) ...[
            const SizedBox(height: 16),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text('Completed', style: context.appText.bodySmall),
                Text(
                  '${((counts[ProjectApiStatus.completed] ?? 0) / total * 100).round()}%',
                  style: context.appText.labelMedium,
                ),
              ],
            ),
            const SizedBox(height: 5),
            ClipRRect(
              borderRadius: BorderRadius.circular(30),
              child: LinearProgressIndicator(
                value: (counts[ProjectApiStatus.completed] ?? 0) / total,
                minHeight: 6,
                backgroundColor: context.appColors.border,
                color: AppColors.brandMint,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class PortfolioRing extends StatelessWidget {
  const PortfolioRing({super.key, required this.counts, required this.track});
  final Map<ProjectApiStatus, int>? counts;
  final Color track;

  @override
  Widget build(BuildContext context) {
    final data = counts;
    final animate = data != null && data.values.any((value) => value > 0) &&
        !MediaQuery.disableAnimationsOf(context) && TickerMode.valuesOf(context).enabled;
    if (!animate) return CustomPaint(painter: _Donut(counts: data, track: track));
    return TweenAnimationBuilder<double>(
      tween: Tween<double>(begin: 0, end: 1),
      duration: const Duration(milliseconds: 420),
      curve: Curves.easeOutCubic,
      builder: (context, progress, _) => CustomPaint(
        painter: _Donut(counts: data, track: track, progress: progress),
      ),
    );
  }
}

class _Donut extends CustomPainter {
  final Map<ProjectApiStatus, int>? counts;
  final Color track;
  final double progress;
  const _Donut({required this.counts, required this.track, this.progress = 1});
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
    var remaining = 2 * math.pi * progress;
    for (final status in OverviewHealth.order) {
      if (remaining <= 0) break;
      final sweep = math.min(remaining, 2 * math.pi * (values[status] ?? 0) / total);
      remaining -= sweep;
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
      oldDelegate.progress != progress ||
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
