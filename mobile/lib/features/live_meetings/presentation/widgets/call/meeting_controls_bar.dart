import 'package:flutter/material.dart';

class MeetingControlAction {
  const MeetingControlAction({
    required this.icon,
    required this.label,
    required this.onPressed,
    this.active = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onPressed;
  final bool active;
}

class MeetingControlsBar extends StatelessWidget {
  const MeetingControlsBar({
    super.key,
    required this.connected,
    required this.primaryActions,
    required this.secondaryActions,
    required this.onLeave,
    this.onJarvis,
    this.onEnd,
    this.closing = false,
  });

  final bool connected;
  final bool closing;
  final List<MeetingControlAction> primaryActions;
  final List<MeetingControlAction> secondaryActions;
  final VoidCallback? onLeave;
  final VoidCallback? onJarvis;
  final VoidCallback? onEnd;

  Future<void> _showMore(BuildContext context) async {
    final selected = await showModalBottomSheet<int>(
      context: context,
      showDragHandle: true,
      useSafeArea: true,
      builder: (context) => ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.only(bottom: 16),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
            child: Text(
              'Meeting tools',
              style: Theme.of(context).textTheme.titleLarge,
            ),
          ),
          for (var i = 0; i < secondaryActions.length; i++)
            ListTile(
              enabled: secondaryActions[i].onPressed != null,
              leading: Icon(secondaryActions[i].icon),
              title: Text(secondaryActions[i].label),
              onTap: secondaryActions[i].onPressed == null
                  ? null
                  : () => Navigator.pop(context, i),
            ),
          if (onEnd != null)
            ListTile(
              leading: Icon(
                Icons.call_end_rounded,
                color: Theme.of(context).colorScheme.error,
              ),
              title: const Text('End for everyone'),
              onTap: () => Navigator.pop(context, secondaryActions.length),
            ),
        ],
      ),
    );

    if (!context.mounted || selected == null) return;

    if (selected == secondaryActions.length) {
      onEnd?.call();
    } else {
      secondaryActions[selected].onPressed?.call();
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;

    return SafeArea(
      top: false,
      minimum: const EdgeInsets.fromLTRB(12, 8, 12, 12),
      child: Center(
        heightFactor: 1,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: colors.surfaceContainer,
              borderRadius: BorderRadius.circular(22),
              border: Border.all(color: colors.outlineVariant),
            ),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (connected) ...[
                    Wrap(
                      alignment: WrapAlignment.center,
                      spacing: 12,
                      runSpacing: 10,
                      children: [
                        for (final action in primaryActions)
                          _ControlButton(action: action),
                        if (secondaryActions.isNotEmpty || onEnd != null)
                          _ControlButton(
                            action: MeetingControlAction(
                              icon: Icons.more_horiz_rounded,
                              label: 'More',
                              onPressed: closing
                                  ? null
                                  : () => _showMore(context),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    const Divider(height: 1),
                    const SizedBox(height: 12),
                  ],
                  Row(
                    children: [
                      if (connected && onJarvis != null) ...[
                        Expanded(
                          child: FilledButton.tonalIcon(
                            onPressed: closing ? null : onJarvis,
                            icon: const Icon(Icons.auto_awesome_rounded),
                            label: const Text('Jarvis'),
                          ),
                        ),
                        const SizedBox(width: 10),
                      ],
                      Expanded(
                        child: FilledButton.icon(
                          style: FilledButton.styleFrom(
                            backgroundColor: colors.error,
                            foregroundColor: colors.onError,
                            minimumSize: const Size(0, 48),
                          ),
                          onPressed: closing ? null : onLeave,
                          icon: closing
                              ? const SizedBox.square(
                                  dimension: 18,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : const Icon(Icons.call_end_rounded),
                          label: Text(closing ? 'Leaving...' : 'Leave'),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ControlButton extends StatelessWidget {
  const _ControlButton({required this.action});

  final MeetingControlAction action;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton.filledTonal(
          tooltip: action.label,
          style: IconButton.styleFrom(
            minimumSize: const Size(48, 48),
            backgroundColor: action.active
                ? colors.primaryContainer
                : colors.surfaceContainerHighest,
            foregroundColor: action.active
                ? colors.onPrimaryContainer
                : colors.onSurface,
          ),
          onPressed: action.onPressed,
          icon: Icon(action.icon),
        ),
        const SizedBox(height: 5),
        Text(action.label, style: theme.textTheme.labelSmall),
      ],
    );
  }
}
