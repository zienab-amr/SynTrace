import 'package:material_ui/material_ui.dart';
import 'package:syntrace/core/theme/app_theme_extension.dart';
import '../../data/notification_repository.dart';

class WorkspaceNotificationCard extends StatelessWidget {
  const WorkspaceNotificationCard({
    super.key,
    required this.notification,
    this.onToggleRead,
    this.onOpen,
    this.openLabel,
    this.onOpenHistory,
    this.onRefreshAccess,
  });
  final WorkspaceNotification notification;
  final VoidCallback? onOpen;
  final String? openLabel;
  final VoidCallback? onToggleRead, onOpenHistory, onRefreshAccess;

  @override
  Widget build(BuildContext context) {
    final n = notification;
    final theme = Theme.of(context);
    final colors = context.appColors;
    final primary = theme.colorScheme.primary;
    final source = n.source.toLowerCase();
    final sourceLabel = source == 'github'
        ? 'GitHub'
        : source == 'jira'
        ? 'Jira'
        : n.source;
    final date = n.createdAtUtc?.toLocal();
    final l10n = MaterialLocalizations.of(context);
    final icon = n.changesAccess
        ? Icons.security
        : n.opensHistory
        ? Icons.chat_bubble_outline
        : source == 'github'
        ? Icons.code_rounded
        : source == 'jira'
        ? Icons.task_alt_rounded
        : Icons.notifications_outlined;
    return Card(
      margin: EdgeInsets.zero,
      color: colors.surface,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(15),
        side: BorderSide(
          color: n.isRead ? colors.border : primary.withValues(alpha: .4),
        ),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(15),
        onTap: onOpen,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Badge(
                    isLabelVisible: !n.isRead,
                    backgroundColor: primary,
                    smallSize: 9,
                    child: Container(
                      width: 38,
                      height: 38,
                      decoration: BoxDecoration(
                        color: n.isRead
                            ? colors.surfaceMuted
                            : colors.infoSurface,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Icon(
                        icon,
                        size: 20,
                        color: n.isRead ? colors.textSecondary : primary,
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          sourceLabel,
                          style: theme.textTheme.labelMedium?.copyWith(
                            color: colors.textSecondary,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          n.title,
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontWeight: n.isRead
                                ? FontWeight.w500
                                : FontWeight.w700,
                          ),
                        ),
                        if (date != null)
                          Text(
                            '${l10n.formatMediumDate(date)} · ${l10n.formatTimeOfDay(TimeOfDay.fromDateTime(date))}',
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: colors.textSecondary,
                            ),
                          ),
                        if (!n.isRead)
                          Text(
                            'Unread',
                            style: theme.textTheme.labelMedium?.copyWith(
                              color: primary,
                            ),
                          ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: n.isRead ? 'Mark unread' : 'Mark read',
                    onPressed: onToggleRead,
                    icon: Icon(
                      n.isRead ? Icons.mark_email_unread_outlined : Icons.done,
                    ),
                  ),
                ],
              ),
              if (n.description.trim().isNotEmpty) ...[
                const SizedBox(height: 10),
                Text(
                  n.description,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: colors.textSecondary,
                    height: 1.45,
                  ),
                ),
              ],
              if ((n.opensHistory && onOpenHistory != null) ||
                  n.changesAccess || openLabel != null) ...[
                const SizedBox(height: 8),
                const Divider(height: 1),
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  children: [
                    if (n.opensHistory && onOpenHistory != null)
                      TextButton(
                        onPressed: onOpenHistory,
                        child: const Text('Open assistant history'),
                      ),
                    if (openLabel != null)
                      TextButton(
                        onPressed: onOpen,
                        child: Text(openLabel!),
                      ),
                    if (n.changesAccess)
                      TextButton(
                        onPressed: onRefreshAccess,
                        child: const Text('Refresh access'),
                      ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
