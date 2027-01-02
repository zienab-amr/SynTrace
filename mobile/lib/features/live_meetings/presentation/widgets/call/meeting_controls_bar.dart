import 'package:material_ui/material_ui.dart';
import 'package:syntrace/core/theme/app_colors.dart';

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

class MeetingControlsBar extends StatefulWidget {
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

  @override
  State<MeetingControlsBar> createState() => _MeetingControlsBarState();
}

class _MeetingControlsBarState extends State<MeetingControlsBar> {
  bool _moreOpen = false;

  Future<void> _showMore() async {
    if (_moreOpen || widget.closing || !widget.connected) return;
    _moreOpen = true;
    final actions = List<MeetingControlAction>.of(widget.secondaryActions);
    final canEnd = widget.onEnd != null;
    try {
      final selected = await showModalBottomSheet<int>(
        context: context,
        isScrollControlled: true,
        showDragHandle: true,
        useSafeArea: true,
        builder: (sheetContext) => ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(sheetContext).height * .72,
          ),
          child: ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 16),
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
                child: Text(
                  'Meeting tools',
                  style: Theme.of(sheetContext).textTheme.titleLarge,
                ),
              ),
              for (var i = 0; i < actions.length; i++)
                ListTile(
                  enabled: actions[i].onPressed != null,
                  leading: Icon(actions[i].icon),
                  title: Text(actions[i].label),
                  onTap: actions[i].onPressed == null
                      ? null
                      : () => Navigator.pop(sheetContext, i),
                ),
              if (canEnd) ...[
                const Divider(),
                ListTile(
                  leading: Icon(
                    Icons.call_end_rounded,
                    color: Theme.of(sheetContext).colorScheme.error,
                  ),
                  title: const Text('End for everyone'),
                  subtitle: const Text('Disconnect all participants'),
                  onTap: () => Navigator.pop(sheetContext, actions.length),
                ),
              ],
            ],
          ),
        ),
      );
      if (!mounted || selected == null || widget.closing || !widget.connected) {
        return;
      }
      if (selected == actions.length && canEnd) {
        widget.onEnd?.call();
      } else if (selected >= 0 && selected < actions.length) {
        // Re-resolve against current actions, not the stale callback in the sheet.
        final matches = widget.secondaryActions.where(
          (action) => action.label == actions[selected].label,
        );
        if (matches.length == 1) matches.single.onPressed?.call();
      }
    } finally {
      _moreOpen = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final actions = <MeetingControlAction>[
      ...widget.primaryActions,
      if (widget.secondaryActions.isNotEmpty || widget.onEnd != null)
        MeetingControlAction(
          icon: Icons.more_horiz_rounded,
          label: 'More',
          onPressed: _showMore,
        ),
    ];
    final showJarvis = widget.connected && widget.onJarvis != null;
    final leave = FilledButton.icon(
      style: FilledButton.styleFrom(
        backgroundColor: AppColors.error,
        foregroundColor: Colors.white,
        disabledBackgroundColor: AppColors.railControl,
        disabledForegroundColor: AppColors.railMuted,
        minimumSize: const Size(0, 48),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
      ),
      onPressed: widget.closing ? null : widget.onLeave,
      icon: widget.closing
          ? const SizedBox.square(
              dimension: 18,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: AppColors.railMuted,
              ),
            )
          : const Icon(Icons.call_end_rounded, size: 20),
      label: Text(widget.closing ? 'Leaving...' : 'Leave'),
    );
    final jarvis = FilledButton.tonalIcon(
      style: FilledButton.styleFrom(
        backgroundColor: AppColors.profileSurface,
        foregroundColor: AppColors.brandIce,
        disabledBackgroundColor: AppColors.railControl,
        disabledForegroundColor: AppColors.railMuted,
        minimumSize: const Size(0, 48),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
      ),
      onPressed: widget.closing ? null : widget.onJarvis,
      icon: const Icon(
        Icons.auto_awesome_rounded,
        color: AppColors.brandBlue,
        size: 20,
      ),
      label: const Text('Jarvis'),
    );
    return SafeArea(
      top: false,
      minimum: const EdgeInsets.fromLTRB(8, 4, 8, 8),
      child: Center(
        heightFactor: 1,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1040),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: AppColors.brandNavy,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: AppColors.borderStrongDark),
            ),
            child: Padding(
              padding: EdgeInsets.all(MediaQuery.sizeOf(context).width < 420 ? 7 : 10),
              child: LayoutBuilder(
                builder: (context, bounds) {
                  if (widget.connected &&
                      (bounds.maxWidth >= 720 ||
                          (bounds.maxWidth >= 480 &&
                              MediaQuery.sizeOf(context).height <= 420)) &&
                      MediaQuery.textScalerOf(context).scale(1) <= 1.3) {
                    return Wrap(
                      alignment: WrapAlignment.center,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: 16,
                      runSpacing: 6,
                      children: [
                        for (final action in actions)
                          _ControlButton(
                            action: action,
                            disabled: widget.closing,
                          ),
                        if (showJarvis) jarvis,
                        leave,
                      ],
                    );
                  }
                  return Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (widget.connected) ...[
                        Wrap(
                          alignment: WrapAlignment.center,
                          spacing: 6,
                          runSpacing: 6,
                          children: [
                            for (final action in actions)
                              _ControlButton(
                                action: action,
                                disabled: widget.closing,
                              ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        const Divider(height: 1, color: AppColors.borderDark),
                        const SizedBox(height: 8),
                      ],
                      LayoutBuilder(
                        builder: (context, constraints) {
                          if (!showJarvis) {
                            return SizedBox(
                              width: double.infinity,
                              child: leave,
                            );
                          }
                          final scale =
                              MediaQuery.textScalerOf(context).scale(14) / 14;
                          if (constraints.maxWidth < 250 || scale > 1.5) {
                            return Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                jarvis,
                                const SizedBox(height: 6),
                                leave,
                              ],
                            );
                          }
                          return Row(
                            children: [
                              Expanded(child: jarvis),
                              const SizedBox(width: 8),
                              Expanded(child: leave),
                            ],
                          );
                        },
                      ),
                    ],
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ControlButton extends StatelessWidget {
  const _ControlButton({required this.action, required this.disabled});
  final MeetingControlAction action;
  final bool disabled;

  @override
  Widget build(BuildContext context) {
    final enabled = !disabled && action.onPressed != null;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Semantics(
          selected: action.active,
          child: IconButton.filledTonal(
            tooltip: action.label,
            style: IconButton.styleFrom(
              minimumSize: const Size(48, 48),
              backgroundColor: action.active
                  ? AppColors.brandMint
                  : AppColors.profileSurface,
              foregroundColor: action.active
                  ? AppColors.onBrandAccent
                  : AppColors.brandIce,
              disabledBackgroundColor: AppColors.railControl,
              disabledForegroundColor: AppColors.railMuted,
              shape: const CircleBorder(),
            ),
            onPressed: enabled ? action.onPressed : null,
            icon: Icon(action.icon, size: 22),
          ),
        ),
        const SizedBox(height: 3),
        Text(
          action.label,
          style: Theme.of(context).textTheme.labelSmall?.copyWith(
            color: enabled ? AppColors.brandIce : AppColors.railMuted,
          ),
        ),
      ],
    );
  }
}
