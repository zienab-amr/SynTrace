import 'package:syntrace/shared/widgets/design_system/workspace_motion.dart';
import 'package:syntrace/shared/widgets/layouts/app_page_scaffold.dart';
import 'package:syntrace/shared/widgets/web_icon.dart';
import 'package:material_ui/material_ui.dart';
import 'package:syntrace/core/theme/app_radius.dart';
import 'package:syntrace/core/theme/app_spacing.dart';
import 'package:syntrace/core/theme/app_theme_extension.dart';

import '../../data/models/live_meeting_room.dart';

/// Presentation only. All permissions, writes and navigation belong to the screen.
class MeetingWorkspaceView extends StatelessWidget {
  const MeetingWorkspaceView({
    super.key,
    required this.rooms,
    required this.page,
    required this.total,
    required this.canCreate,
    required this.creating,
    required this.onCreate,
    required this.onOpen,
    required this.onRefresh,
    this.onPrevious,
    this.onNext,
  });

  final List<LiveMeetingRoom> rooms;
  final int page;
  final int total;
  final bool canCreate;
  final bool creating;
  final VoidCallback onCreate;
  final ValueChanged<LiveMeetingRoom> onOpen;
  final Future<void> Function() onRefresh;
  final VoidCallback? onPrevious;
  final VoidCallback? onNext;

  @override
  Widget build(BuildContext context) {
    final live = <LiveMeetingRoom>[];
    final pending = <LiveMeetingRoom>[];
    final history = <LiveMeetingRoom>[];
    for (final room in rooms) {
      if (room.isActive) {
        live.add(room);
      } else if (room.isTerminal) {
        history.add(room);
      } else {
        pending.add(room);
      }
    }
    final sections = [
      ('Live now', live),
      ('Other open meetings', pending),
      ('Past meetings', history),
    ];

    return LayoutBuilder(
      builder: (context, constraints) {
        final inset = constraints.maxWidth <= 760
            ? AppSpacing.lg
            : AppSpacing.desktopPage;
        return Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1100),
            child: RefreshIndicator(
              onRefresh: onRefresh,
              child: ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: EdgeInsets.fromLTRB(inset, 12, inset, 24),
                children: [
                  _WorkspaceIntro(
                    total: total,
                    canCreate: canCreate,
                    creating: creating,
                    onCreate: onCreate,
                  ),
                  const SizedBox(height: 16),
                  if (rooms.isEmpty)
                    _EmptyMeetings(total: total, canCreate: canCreate),
                  for (final (name, items) in sections)
                    if (items.isNotEmpty) ...[
                      _SectionTitle(title: name, count: items.length),
                      for (final (i, room) in items.indexed)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: WorkspaceArrival(
                            index: i,
                            child: _MeetingCard(
                              room: room,
                              onOpen: () => onOpen(room),
                            ),
                          ),
                        ),
                    ],
                  if (total > 20 ||
                      page > 1 ||
                      onNext != null ||
                      onPrevious != null)
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        IconButton(
                          tooltip: 'Previous page',
                          onPressed: onPrevious,
                          icon: const WebIcon(Icons.chevron_left_rounded),
                        ),
                        Flexible(
                          child: Text(
                            'Page $page',
                            textAlign: TextAlign.center,
                          ),
                        ),
                        IconButton(
                          tooltip: 'Next page',
                          onPressed: onNext,
                          icon: const WebIcon(Icons.chevron_right_rounded),
                        ),
                      ],
                    ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _WorkspaceIntro extends StatelessWidget {
  const _WorkspaceIntro({
    required this.total,
    required this.canCreate,
    required this.creating,
    required this.onCreate,
  });
  final int total;
  final bool canCreate;
  final bool creating;
  final VoidCallback onCreate;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const WorkspaceBanner(
          caption: 'MEETING WORKSPACE',
          mark: Icon(Icons.video_camera_front_outlined),
          title: 'Collaborate in real time',
          description: 'Join project conversations and review their outcomes.',
        ),
        const SizedBox(height: 12),
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 10, runSpacing: 8,
          children: [
            Text(
              '$total accessible ${total == 1 ? 'meeting' : 'meetings'}',
              style: Theme.of(context).textTheme.labelLarge?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
            if (canCreate)
              FilledButton.icon(
                onPressed: creating ? null : onCreate,
                icon: creating
                    ? const SizedBox.square(
                        dimension: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const WebIcon(Icons.add_rounded),
                label: Text(creating ? 'Creating...' : 'New meeting'),
              ),
          ],
        ),
      ],
    );
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle({required this.title, required this.count});
  final String title;
  final int count;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 6, bottom: 10),
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 8, runSpacing: 4,
        children: [
          Text(title, style: context.appText.titleMedium),
          Text(
            '$count on this page',
            style: context.appText.labelSmall?.copyWith(
              color: context.appColors.textSecondary,
            ),
          ),
        ],
      ),
    );
  }
}

class _MeetingCard extends StatelessWidget {
  const _MeetingCard({required this.room, required this.onOpen});
  final LiveMeetingRoom room;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final text = context.appText;
    final scheme = Theme.of(context).colorScheme;
    final (label, accent, background, icon) = switch (room.status) {
      LiveMeetingStatus.created => (
        'Not started',
        scheme.primary,
        colors.selected,
        Icons.event_outlined,
      ),
      LiveMeetingStatus.starting => (
        'Starting',
        colors.warning,
        colors.warningSurface,
        Icons.sync_rounded,
      ),
      LiveMeetingStatus.active => (
        'In progress',
        colors.success,
        colors.successSurface,
        Icons.videocam_outlined,
      ),
      LiveMeetingStatus.ending => (
        'Ending',
        colors.warning,
        colors.warningSurface,
        Icons.hourglass_bottom_rounded,
      ),
      LiveMeetingStatus.ended => (
        'Ended',
        colors.textSecondary,
        colors.surfaceMuted,
        Icons.event_available_outlined,
      ),
      LiveMeetingStatus.cancelled => (
        'Cancelled',
        colors.textSecondary,
        colors.surfaceMuted,
        Icons.event_busy_outlined,
      ),
      LiveMeetingStatus.failed => (
        'Meeting failed',
        colors.error,
        colors.errorSurface,
        Icons.error_outline_rounded,
      ),
    };
    final String? processing = room.status != LiveMeetingStatus.ended
        ? null
        : switch (room.processingStatus) {
            MeetingProcessingStatus.notStarted => 'Analysis not started',
            MeetingProcessingStatus.running => 'Analysis in progress',
            MeetingProcessingStatus.finalizing => 'Finalizing analysis',
            MeetingProcessingStatus.completed => 'Processing complete',
            MeetingProcessingStatus.failed => 'Analysis unavailable',
          };
    final date = (room.startedAtUtc ?? room.createdAtUtc).toLocal();
    final localizations = MaterialLocalizations.of(context);
    final dateLabel =
        '${localizations.formatMediumDate(date)} · ${localizations.formatTimeOfDay(TimeOfDay.fromDateTime(date))}';

    return Material(
      color: colors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: AppRadius.large,
        side: BorderSide(color: colors.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onOpen,
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.lg),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: background,
                      borderRadius: AppRadius.medium,
                    ),
                    child: WebIcon(icon, color: accent, size: 22),
                  ),
                  const SizedBox(width: AppSpacing.md),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          room.title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: text.titleMedium,
                        ),
                        const SizedBox(height: AppSpacing.xs),
                        Text(
                          dateLabel,
                          style: text.bodySmall?.copyWith(
                            color: colors.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: AppSpacing.xs),
                  WebIcon(
                    Icons.chevron_right_rounded,
                    color: colors.textSecondary,
                  ),
                ],
              ),
              const SizedBox(height: AppSpacing.md),
              Wrap(
                spacing: AppSpacing.sm,
                runSpacing: AppSpacing.xs,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 9,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      color: background,
                      borderRadius: AppRadius.pill,
                    ),
                    child: Text(
                      label,
                      style: text.labelMedium?.copyWith(color: accent),
                    ),
                  ),
                  if (room.isHost)
                    Text(
                      'You host',
                      style: text.labelSmall?.copyWith(
                        color: colors.textSecondary,
                      ),
                    ),
                  if (processing != null)
                    Text(
                      processing,
                      style: text.labelSmall?.copyWith(
                        color: colors.textSecondary,
                      ),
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

class _EmptyMeetings extends StatelessWidget {
  const _EmptyMeetings({required this.total, required this.canCreate});
  final int total;
  final bool canCreate;

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    return Container(
      padding: const EdgeInsets.all(AppSpacing.xxl),
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: AppRadius.large,
        border: Border.all(color: colors.border),
      ),
      child: Column(
        children: [
          Container(
            width: 64,
            height: 64,
            decoration: BoxDecoration(
              color: colors.selected,
              borderRadius: AppRadius.extraLarge,
            ),
            child: WebIcon(
              Icons.video_camera_front_outlined,
              color: Theme.of(context).colorScheme.primary,
              size: 32,
            ),
          ),
          const SizedBox(height: AppSpacing.lg),
          Text(
            total == 0 ? 'No meetings yet' : 'No meetings on this page',
            style: context.appText.titleMedium,
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: AppSpacing.sm),
          Text(
            total != 0
                ? 'Try another page or refresh the list.'
                : canCreate
                ? 'Create your first meeting to start a project conversation.'
                : 'Meetings available to your account will appear here.',
            textAlign: TextAlign.center,
            style: context.appText.bodyMedium?.copyWith(
              color: colors.textSecondary,
            ),
          ),
        ],
      ),
    );
  }
}
