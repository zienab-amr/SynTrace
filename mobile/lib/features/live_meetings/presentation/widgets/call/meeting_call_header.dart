import 'package:flutter/material.dart';

import 'meeting_connection_view.dart';
import 'meeting_duration.dart';

class MeetingCallHeader extends StatelessWidget {
  const MeetingCallHeader({
    super.key,
    required this.title,
    required this.phase,
    this.startedAt,
    this.endedAt,
  });

  final String title;
  final MeetingConnectionPhase phase;
  final DateTime? startedAt;
  final DateTime? endedAt;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    final connected = phase == MeetingConnectionPhase.connected;

    final label = switch (phase) {
      MeetingConnectionPhase.connected => 'Connected',
      MeetingConnectionPhase.connecting => 'Connecting',
      MeetingConnectionPhase.reconnecting => 'Reconnecting',
      MeetingConnectionPhase.disconnected => 'Disconnected',
      MeetingConnectionPhase.restricted => 'Access unavailable',
    };

    final accent = connected
        ? const Color(0xFF34C59A)
        : colors.onSurfaceVariant;

    return Row(
      children: [
        Expanded(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.titleMedium,
              ),
              const SizedBox(height: 4),
              Row(
                children: [
                  Container(
                    width: 7,
                    height: 7,
                    decoration: BoxDecoration(
                      color: accent,
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(
                      label,
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: accent,
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        if (connected && startedAt != null) ...[
          const SizedBox(width: 8),
          Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text('Room duration', style: theme.textTheme.labelSmall),
              MeetingDuration(startedAt: startedAt, endedAt: endedAt),
            ],
          ),
        ],
      ],
    );
  }
}
