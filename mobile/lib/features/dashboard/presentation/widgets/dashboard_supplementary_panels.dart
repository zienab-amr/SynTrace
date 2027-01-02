import 'package:syntrace/shared/widgets/web_icon.dart';
import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';
import 'package:syntrace/core/cache/cache_scope.dart';
import 'package:syntrace/core/cache/cache_session_guard.dart';
import 'package:syntrace/core/permissions/knowledge_permission_policy.dart';
import 'package:syntrace/core/permissions/permission_runtime.dart';
import 'package:syntrace/core/router/routes.dart';
import 'package:syntrace/core/theme/app_theme_extension.dart';
import 'package:syntrace/features/meetings/data/models/knowledge_source_model.dart';
import 'package:syntrace/features/meetings/data/repositories/meeting_notes_repository.dart';
import 'package:syntrace/features/settings/data/repositories/github_repository.dart';
import 'package:syntrace/features/settings/data/repositories/jira_repository.dart';

/// Reads only the authorized company connection status and a bounded page of
/// meeting sources. No local persistence, synthetic counts or guessed status.
class DashboardSupplementaryPanels extends StatefulWidget {
  final bool refreshing;
  const DashboardSupplementaryPanels({super.key, required this.refreshing});

  @override
  State<DashboardSupplementaryPanels> createState() =>
      _DashboardSupplementaryPanelsState();
}

class _DashboardSupplementaryPanelsState
    extends State<DashboardSupplementaryPanels> {
  CacheSessionGuard? _guard;
  late Future<_SupplementaryData> _future;

  @override
  void initState() {
    super.initState();
    _start();
  }

  @override
  void didUpdateWidget(covariant DashboardSupplementaryPanels oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!oldWidget.refreshing && widget.refreshing) _start();
  }

  void _start() {
    final scope = CacheScope.fromCurrentUser();
    _guard = null;
    if (scope != null) {
      try {
        _guard = CacheSessionGuard.capture(scope);
      } catch (_) {
        // A stale authorization boundary must not load or display data.
      }
    }
    final guard = _guard;
    _future = guard == null
        ? Future.value(const _SupplementaryData())
        : _load(guard);
  }

  Future<_SupplementaryData> _load(CacheSessionGuard guard) async {
    final access = PermissionRuntime.instance.cubit.state;
    final meetings =
        KnowledgePermissionPolicy.canReadKind(
          KnowledgeSourceKind.meetingNotes,
          access.allows,
        )
        ? _meetings(guard)
        : Future<List<KnowledgeSourceSummary>?>.value(null);
    final jira = access.allows('Jira.Sync')
        ? _jira(guard)
        : Future<String?>.value(null);
    final github = access.allows('GitHub.ManageCompanyConnection')
        ? _github(guard)
        : Future<String?>.value(null);
    final result = _SupplementaryData(
      meetings: await meetings,
      jira: await jira,
      github: await github,
    );
    if (!guard.isValid ||
        PermissionRuntime.instance.cubit.state.snapshot == null) {
      return const _SupplementaryData();
    }
    return result;
  }

  Future<List<KnowledgeSourceSummary>?> _meetings(
    CacheSessionGuard guard,
  ) async {
    try {
      final rows = await MeetingNotesRepository().getFilteredSources(
        kind: KnowledgeSourceKind.meetingNotes,
        take: 100,
      );
      guard.ensureValid();
      final access = PermissionRuntime.instance.cubit.state;
      if (access.snapshot == null) return null;
      return rows
          .where(
            (row) =>
                row.isMeeting &&
                KnowledgePermissionPolicy.canReadSource(
                  row,
                  access.allows,
                  isCompanyAdmin: access.isCompanyManager,
                ),
          )
          .toList(growable: false);
    } catch (_) {
      return null;
    }
  }

  bool _jiraDisconnected(Response? response) =>
      response?.statusCode == 404 &&
      response?.data is Map &&
      (response!.data as Map)['message'] == 'Connect Jira first.';

  Future<String?> _jira(CacheSessionGuard guard) async {
    try {
      final response = await JiraRepository().checkJiraStatus();
      guard.ensureValid();
      if (_jiraDisconnected(response)) return 'Not connected';
      final code = response.statusCode ?? 0;
      final data = response.data;
      if (code >= 200 &&
          code < 300 &&
          data is Map &&
          data['site'] is String &&
          (data['site'] as String).trim().isNotEmpty) {
        return 'Connected';
      }
    } on DioException catch (error) {
      if (guard.isValid && _jiraDisconnected(error.response)) {
        return 'Not connected';
      }
    } catch (_) {
      // Unavailable is distinct from disconnected.
    }
    return null;
  }

  Future<String?> _github(CacheSessionGuard guard) async {
    try {
      final response = await GitHubRepository().getGitHubCompanyStatus();
      guard.ensureValid();
      final code = response.statusCode ?? 0;
      final data = response.data;
      if (code >= 200 &&
          code < 300 &&
          data is Map &&
          data['connected'] is bool) {
        if (data['suspended'] == true) return 'Suspended';
        return data['connected'] == true ? 'Connected' : 'Not connected';
      }
    } catch (_) {
      // Unavailable is distinct from disconnected.
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final access = PermissionRuntime.instance.cubit.state;
    final pending = access.allows('Meetings.ReadPending');
    final approved = access.allows('Meetings.ReadApproved');
    final jira = access.allows('Jira.Sync');
    final github = access.allows('GitHub.ManageCompanyConnection');
    final showMeetings = pending || approved;
    final showConnections = jira || github;
    if (access.snapshot == null || (!showMeetings && !showConnections)) {
      return const SizedBox.shrink();
    }
    return FutureBuilder<_SupplementaryData>(
      future: _future,
      builder: (context, snapshot) {
        final loading = snapshot.connectionState != ConnectionState.done;
        final data = !loading && _guard?.isValid == true ? snapshot.data : null;
        return LayoutBuilder(
          builder: (context, constraints) {
            final paired =
                showMeetings && showConnections && constraints.maxWidth >= 920;
            final meetings = _MeetingPipeline(
              rows: data?.meetings,
              loading: loading,
              pending: pending,
              approved: approved,
              width: paired
                  ? (constraints.maxWidth - 16) * .60
                  : constraints.maxWidth,
            );
            final connections = _ConnectionsPanel(
              jira: jira ? data?.jira : null,
              github: github ? data?.github : null,
              jiraAllowed: jira,
              githubAllowed: github,
              loading: loading,
            );
            if (paired) {
              return IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(flex: 3, child: meetings),
                    const SizedBox(width: 16),
                    Expanded(flex: 2, child: connections),
                  ],
                ),
              );
            }
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (showMeetings) meetings,
                if (showMeetings && showConnections) const SizedBox(height: 12),
                if (showConnections) connections,
              ],
            );
          },
        );
      },
    );
  }
}

class _SupplementaryData {
  final List<KnowledgeSourceSummary>? meetings;
  final String? jira, github;
  const _SupplementaryData({this.meetings, this.jira, this.github});
}

class _DashboardPanel extends StatelessWidget {
  final Widget child;
  const _DashboardPanel({required this.child});
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(
      color: context.appColors.surface,
      border: Border.all(color: context.appColors.borderStrong),
      borderRadius: BorderRadius.circular(14),
    ),
    child: child,
  );
}

class _SectionHeading extends StatelessWidget {
  final String eyebrow, title, subtitle, action, route;
  const _SectionHeading({
    required this.eyebrow,
    required this.title,
    required this.subtitle,
    required this.action,
    required this.route,
  });
  @override
  Widget build(BuildContext context) => Wrap(
    spacing: 12,
    runSpacing: 5,
    alignment: WrapAlignment.spaceBetween,
    crossAxisAlignment: WrapCrossAlignment.center,
    children: [
      Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            eyebrow,
            style: context.appText.labelSmall?.copyWith(
              fontSize: 10,
              letterSpacing: .8,
              color: context.appColors.textSecondary,
            ),
          ),
          const SizedBox(height: 3),
          Text(
            title,
            style: context.appText.titleMedium?.copyWith(
              fontWeight: FontWeight.w700,
              fontSize: 17,
            ),
          ),
          Text(
            subtitle,
            style: context.appText.bodySmall?.copyWith(
              color: context.appColors.textSecondary,
              fontSize: 12,
            ),
          ),
        ],
      ),
      TextButton.icon(
        onPressed: () => context.go(route),
        icon: const WebIcon(Icons.arrow_forward, size: 15),
        label: Text(action),
      ),
    ],
  );
}

class _MeetingPipeline extends StatelessWidget {
  final List<KnowledgeSourceSummary>? rows;
  final bool loading, pending, approved;
  final double width;
  const _MeetingPipeline({
    required this.rows,
    required this.loading,
    required this.pending,
    required this.approved,
    required this.width,
  });

  String _count(bool allowed, bool Function(KnowledgeSourceSummary) match) {
    if (!allowed || rows == null) return '—';
    return '${rows!.where(match).length}';
  }

  @override
  Widget build(BuildContext context) {
    final items = <(String, String)>[
      if (pending)
        (
          'Awaiting review',
          _count(
            pending,
            (r) => r.status == KnowledgeSourceStatus.awaitingReview,
          ),
        ),
      if (pending)
        (
          'Extraction failed',
          _count(
            pending,
            (r) => r.status == KnowledgeSourceStatus.extractionFailed,
          ),
        ),
      if (pending)
        ('Processing', _count(pending, (r) => r.status.isProcessing)),
      if (approved)
        ('Published', _count(approved, (r) => r.status.isPublished)),
    ];
    final columns = width >= 560
        ? 4
        : width >= 290
        ? 2
        : 1;
    final tileWidth = ((width - 34 - (columns - 1) * 8) / columns)
        .clamp(0.0, double.infinity)
        .toDouble();
    return _DashboardPanel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const _SectionHeading(
            eyebrow: 'MEETING NOTES',
            title: 'Review pipeline',
            subtitle: 'Authorized meeting source snapshot',
            action: 'Open meetings',
            route: AppRoutes.meetings,
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final item in items)
                SizedBox(
                  width: tileWidth,
                  child: Container(
                    constraints: const BoxConstraints(minHeight: 68),
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: context.appColors.surfaceMuted,
                      border: Border.all(color: context.appColors.border),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          item.$2,
                          style: context.appText.titleLarge?.copyWith(
                            fontSize: 23,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        Text(
                          item.$1,
                          style: context.appText.bodySmall?.copyWith(
                            fontSize: 11,
                            color: context.appColors.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            loading
                ? 'Loading meeting status…'
                : rows == null
                ? 'Meeting status is unavailable.'
                : rows!.isEmpty
                ? 'No accessible meeting notes.'
                : 'Counts reflect up to 100 accessible records. — means restricted or unavailable.',
            style: context.appText.bodySmall?.copyWith(
              color: context.appColors.textSecondary,
              fontSize: 11,
            ),
          ),
        ],
      ),
    );
  }
}

class _ConnectionsPanel extends StatelessWidget {
  final String? jira, github;
  final bool jiraAllowed, githubAllowed, loading;
  const _ConnectionsPanel({
    required this.jira,
    required this.github,
    required this.jiraAllowed,
    required this.githubAllowed,
    required this.loading,
  });
  @override
  Widget build(BuildContext context) => _DashboardPanel(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const _SectionHeading(
          eyebrow: 'CONNECTIONS',
          title: 'Integrations',
          subtitle: 'Company-level connection state',
          action: 'Manage',
          route: '/settings?tab=integrations',
        ),
        const SizedBox(height: 12),
        _ConnectionRow(
          name: 'Jira',
          status: jiraAllowed
              ? (loading ? 'Checking…' : jira ?? 'Unavailable')
              : 'Restricted',
        ),
        const SizedBox(height: 8),
        _ConnectionRow(
          name: 'GitHub',
          status: githubAllowed
              ? (loading ? 'Checking…' : github ?? 'Unavailable')
              : 'Restricted',
        ),
      ],
    ),
  );
}

class _ConnectionRow extends StatelessWidget {
  final String name, status;
  const _ConnectionRow({required this.name, required this.status});
  @override
  Widget build(BuildContext context) {
    final color = status == 'Connected'
        ? (context.isDarkMode
              ? const Color(0xFF5EE4BC)
              : const Color(0xFF087C65))
        : context.appColors.textSecondary;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        border: Border.all(color: context.appColors.border),
        borderRadius: BorderRadius.circular(9),
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              name,
              style: context.appText.titleSmall?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          const SizedBox(width: 8),
          Flexible(
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
              decoration: BoxDecoration(
                color: color.withValues(alpha: .10),
                borderRadius: BorderRadius.circular(6),
              ),
              child: Text(
                status,
                textAlign: TextAlign.end,
                style: context.appText.labelSmall?.copyWith(
                  color: color,
                  fontSize: 11,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
