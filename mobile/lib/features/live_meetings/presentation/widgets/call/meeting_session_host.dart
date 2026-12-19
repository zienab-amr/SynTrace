part of '../../screens/live_meeting_call_screen.dart';

/// Kept above the router so replacing a project or shell route cannot destroy
/// the call. Only the exact route owned by this host can be removed on exit.
class MeetingSessionHost extends StatefulWidget {
  const MeetingSessionHost({super.key, required this.child});
  final Widget child;

  static MeetingSessionHostState of(BuildContext context) =>
      context.findAncestorStateOfType<MeetingSessionHostState>()!;

  @override
  State<MeetingSessionHost> createState() => MeetingSessionHostState();
}

class MeetingSessionHostState extends State<MeetingSessionHost> {
  MeetingSession? _session;
  NavigatorState? _navigator;
  MaterialPageRoute<void>? _route;
  bool _reserved = false;

  // Claim before calling /join. A second lobby must not mint credentials
  // that can evict the existing participant with the same identity.
  bool reserve() {
    if (_reserved || _session != null) return false;
    _reserved = true;
    return true;
  }

  void releaseReservation() => _reserved = false;

  Future<void> begin(NavigatorState navigator, MeetingSession session) async {
    if (!_reserved || _session != null || !mounted) {
      session.dispose();
      throw StateError('A meeting is already active.');
    }
    _session = session;
    _navigator = navigator;
    restore();
    final analyze = await session.completed;
    if (!mounted || !identical(session, _session)) return;
    final route = _route;
    final showResults =
        analyze &&
        route?.isCurrent == true &&
        session._repository.isCurrent &&
        navigator.mounted;
    _route = null;
    _session = null;
    _navigator = null;
    _reserved = false;
    if (route != null && route.isActive) {
      route.navigator?.removeRoute(route);
    }
    session.dispose();
    setState(() {});
    if (showResults) {
      unawaited(
        navigator.push<void>(
          MaterialPageRoute(
            builder: (_) => MeetingFinalizationScreen(
              meetingId: session._meeting.id,
              projectId: session._meeting.projectId,
            ),
          ),
        ),
      );
    }
  }

  void restore() {
    final session = _session;
    final navigator = _navigator;
    if (session == null ||
        !session._alive ||
        _route != null ||
        navigator == null ||
        !navigator.mounted) {
      return;
    }
    final route = MaterialPageRoute<void>(
      builder: (_) => _CallRoute(
        session: session,
        minimize: () {
          if (_route?.isCurrent == true) navigator.pop();
        },
      ),
    );
    setState(() => _route = route);
    unawaited(navigator.push<void>(route));
    // Wait for the outgoing route to unmount before reserving bar height.
    unawaited(
      route.completed.whenComplete(() {
        if (mounted && identical(_route, route)) {
          setState(() => _route = null);
        }
      }),
    );
  }

  @override
  void dispose() {
    _session?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final session = _session;
    final mini = session != null && _route == null;
    return Column(
      children: [
        if (mini)
          Overlay.wrap(
            alwaysSizeToContent: true,
            clipBehavior: Clip.none,
            child: ListenableBuilder(
              listenable: session,
              builder: (context, _) => session._miniBar(context, restore),
            ),
          ),
        Expanded(
          key: const ValueKey('workspace'),
          child: MediaQuery.removePadding(
            context: context,
            removeTop: mini,
            child: widget.child,
          ),
        ),
      ],
    );
  }
}

// Keep sheets and confirmation dialogs inside the call. Termination removes
// them together without popping workspace navigation or unrelated dialogs.
class _CallRoute extends StatefulWidget {
  const _CallRoute({required this.session, required this.minimize});
  final MeetingSession session;
  final VoidCallback minimize;
  @override
  State<_CallRoute> createState() => _CallRouteState();
}

class _CallRouteState extends State<_CallRoute> {
  final _key = GlobalKey<NavigatorState>();

  @override
  Widget build(BuildContext context) => NavigatorPopHandler<void>(
    onPopWithResult: (_) => _key.currentState?.maybePop(),
    child: Navigator(
      key: _key,
      onGenerateRoute: (_) => MaterialPageRoute<void>(
        builder: (_) => LiveMeetingCallScreen(
          session: widget.session,
          minimize: widget.minimize,
        ),
      ),
    ),
  );
}

extension _MiniMeeting on MeetingSession {
  Widget _miniBar(BuildContext context, VoidCallback restore) {
    if (!_alive || (!_repository.isCurrent && !_recovering)) {
      return const SizedBox.shrink();
    }
    final colors = Theme.of(context).colorScheme;
    final canChange =
        _connectionPhase == MeetingConnectionPhase.connected &&
        !_closing &&
        !_mediaBusy &&
        !_localExitRequested;
    return Material(
      color: colors.surfaceContainerHigh,
      child: SafeArea(
        bottom: false,
        child: Row(
          children: [
            Expanded(
              child: InkWell(
                onTap: restore,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 6,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _recovering
                            ? 'Checking access…'
                            : _sharing
                            ? 'Sharing screen'
                            : _meeting.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        child: _connected && !_closing
                            ? MeetingDuration(
                                startedAt: _meeting.startedAtUtc,
                                elapsed: _lifecycle.connectedDuration,
                              )
                            : Text(
                                _closing
                                    ? 'Leaving…'
                                    : 'Return • ${_connectionPhase.name}',
                              ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            IconButton(
              tooltip: _mic ? 'Mute microphone' : 'Unmute microphone',
              icon: Icon(_mic ? Icons.mic : Icons.mic_off),
              onPressed: canChange ? () => _toggleMedia(camera: false) : null,
            ),
            IconButton(
              tooltip: _camera ? 'Turn camera off' : 'Turn camera on',
              icon: Icon(_camera ? Icons.videocam : Icons.videocam_off),
              onPressed: canChange ? () => _toggleMedia(camera: true) : null,
            ),
            IconButton(
              tooltip: 'Return to meeting',
              onPressed: restore,
              icon: const Icon(Icons.open_in_full),
            ),
            IconButton(
              tooltip: 'Leave meeting',
              onPressed: _closing ? null : _leaveLocally,
              icon: Icon(Icons.call_end, color: colors.error),
            ),
          ],
        ),
      ),
    );
  }
}
