import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'meeting_connection_view.dart';
import 'meeting_duration.dart';

class MeetingCallHeader extends StatelessWidget {
  const MeetingCallHeader({
    super.key,
    required this.title,
    required this.phase,
    required this.connectedDuration,
    this.startedAt,
    this.endedAt,
  });

  final String title;
  final MeetingConnectionPhase phase;
  final Stopwatch connectedDuration;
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

    final accent = connected ? colors.primary : colors.onSurfaceVariant;

    return Row(
      children: [
        Expanded(
          flex: 2,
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
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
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
        if (connected) ...[
          const SizedBox(width: 12),
          Expanded(
            child: FittedBox(
              alignment: Alignment.centerRight,
              fit: BoxFit.scaleDown,
              child: startedAt == null
                  ? _ConnectedTimer(stopwatch: connectedDuration)
                  : Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Text(
                          'Room duration',
                          style: theme.textTheme.labelSmall,
                        ),
                        MeetingDuration(
                          startedAt: startedAt,
                          endedAt: endedAt,
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
            ),
          ),
        ],
      ],
    );
  }
}

class _ConnectedTimer extends StatefulWidget {
  const _ConnectedTimer({required this.stopwatch});

  final Stopwatch stopwatch;

  @override
  State<_ConnectedTimer> createState() => _ConnectedTimerState();
}

class _ConnectedTimerState extends State<_ConnectedTimer> {
  Timer? _timer;

  @override
  void initState() {
    super.initState();

    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  String get _formattedDuration {
    final elapsed = widget.stopwatch.elapsed;

    final hours = elapsed.inHours.toString().padLeft(2, '0');

    final minutes = elapsed.inMinutes.remainder(60).toString().padLeft(2, '0');

    final seconds = elapsed.inSeconds.remainder(60).toString().padLeft(2, '0');

    return '$hours:$minutes:$seconds';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Text('Connected time', style: theme.textTheme.labelSmall),
        Text(
          _formattedDuration,
          style: theme.textTheme.titleMedium?.copyWith(
            fontWeight: FontWeight.w600,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ],
    );
  }
}
