import 'package:material_ui/material_ui.dart';

enum MeetingConnectionPhase {
  connecting,
  reconnecting,
  disconnected,
  restricted,
  connected,
}

class MeetingConnectionView extends StatelessWidget {
  const MeetingConnectionView({
    super.key,
    required this.phase,
    this.onReconnect,
    this.onReturnToLobby,
    this.messageOverride,
  });

  final MeetingConnectionPhase phase;
  final String? messageOverride;
  final VoidCallback? onReconnect, onReturnToLobby;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    final pending =
        phase == MeetingConnectionPhase.connecting ||
        phase == MeetingConnectionPhase.reconnecting;

    final (title, message, icon) = switch (phase) {
      MeetingConnectionPhase.connecting => (
        'Joining your meeting',
        'Establishing a secure connection.',
        Icons.video_camera_front_outlined,
      ),
      MeetingConnectionPhase.reconnecting => (
        'Reconnecting',
        'Restoring your meeting connection.',
        Icons.sync_rounded,
      ),
      MeetingConnectionPhase.disconnected => (
        'Connection interrupted',
        'Reconnect securely to continue your meeting.',
        Icons.wifi_off_rounded,
      ),
      MeetingConnectionPhase.restricted => (
        'Meeting access unavailable',
        'Return to the lobby to verify your access.',
        Icons.shield_outlined,
      ),
      MeetingConnectionPhase.connected => (
        'You are connected',
        'Waiting for participants to become available.',
        Icons.people_outline_rounded,
      ),
    };

    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 380),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 88,
                height: 88,
                decoration: BoxDecoration(
                  color: colors.primary.withValues(alpha: .10),
                  borderRadius: BorderRadius.circular(28),
                ),
                child: Icon(icon, size: 40, color: colors.primary),
              ),
              const SizedBox(height: 24),
              Text(
                title,
                textAlign: TextAlign.center,
                style: theme.textTheme.titleLarge,
              ),
              const SizedBox(height: 10),
              Text(
                messageOverride ?? message,
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: colors.onSurfaceVariant,
                  height: 1.5,
                ),
              ),
              if (pending) ...[
                const SizedBox(height: 24),
                const SizedBox(
                  width: 24,
                  height: 24,
                  child: CircularProgressIndicator(strokeWidth: 2.5),
                ),
              ],
              if (phase == MeetingConnectionPhase.restricted &&
                  onReturnToLobby != null)
                FilledButton(
                  onPressed: onReturnToLobby,
                  child: const Text('Return to lobby'),
                ),
              if (phase == MeetingConnectionPhase.disconnected &&
                  onReconnect != null) ...[
                const SizedBox(height: 24),
                FilledButton.icon(
                  onPressed: onReconnect,
                  icon: const Icon(Icons.refresh_rounded),
                  label: const Text('Reconnect'),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
