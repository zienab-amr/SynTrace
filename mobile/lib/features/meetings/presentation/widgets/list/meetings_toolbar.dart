import 'package:material_ui/material_ui.dart';

class MeetingsToolbar extends StatelessWidget {
  final int meetingCount;
  final int processingCount;
  final bool hasRefreshError;
  final VoidCallback? onRefresh;
  final Widget? trailing;
  const MeetingsToolbar({
    super.key,
    required this.meetingCount,
    required this.processingCount,
    required this.hasRefreshError,
    this.onRefresh,
    this.trailing,
  });
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '$meetingCount Meetings',
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),

              if (processingCount > 0) ...[
                const SizedBox(height: 4),

                Row(
                  children: [
                    if (!hasRefreshError)
                      const SizedBox(
                        width: 11,
                        height: 11,
                        child: CircularProgressIndicator(strokeWidth: 1.5),
                      ),

                    const SizedBox(width: 6),

                    Flexible(
                      child: Text(
                        hasRefreshError
                            ? '$processingCount last reported processing'
                            : '$processingCount processing',
                        style: theme.textTheme.bodySmall,
                      ),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),

        ?trailing,
        if (onRefresh != null && MediaQuery.sizeOf(context).width > 760)
          IconButton(
            tooltip: 'Refresh meetings',
            onPressed: onRefresh,
            icon: const Icon(Icons.refresh_rounded),
          ),
      ],
    );
  }
}
