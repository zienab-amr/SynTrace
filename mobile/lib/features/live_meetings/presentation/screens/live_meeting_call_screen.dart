import '../controllers/meeting_access_controller.dart';
import '../widgets/call/meeting_duration.dart';
import '../widgets/call/meeting_participant_grid.dart';
import '../widgets/call/meeting_controls_bar.dart';
import '../controllers/meeting_screen_share_controller.dart';
import '../controllers/meeting_lifecycle_controller.dart';
import '../widgets/call/live_participant_tile.dart';
import '../widgets/call/meeting_call_header.dart';
import '../widgets/call/meeting_connection_view.dart';
import '../widgets/participants/meeting_participants_panel.dart';
import 'meeting_finalization_screen.dart';

import '../widgets/invitations/meeting_invitations_panel.dart';

import 'package:flutter/foundation.dart';

import '../cubit/meeting_intelligence_controller.dart';
import '../widgets/copilot/meeting_intelligence_panel.dart';

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:livekit_client/livekit_client.dart' as lk;
import 'package:syntrace/core/permissions/permission_runtime.dart';
import 'package:syntrace/core/services/current_user_service.dart';

import '../../data/models/live_meeting_room.dart';
import '../../data/models/live_meeting_credentials.dart';
import '../../data/repositories/live_meeting_repository.dart';

part '../controllers/meeting_session.dart';
part '../widgets/call/meeting_session_host.dart';

class LiveMeetingCallScreen extends StatelessWidget {
  const LiveMeetingCallScreen({
    super.key,
    required this.session,
    required this.minimize,
  });
  final MeetingSession session;
  final VoidCallback minimize;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: session,
    builder: (context, _) => session._alive
        ? session._callView(context, minimize)
        : const SizedBox.shrink(),
  );
}

extension _MeetingViews on MeetingSession {
  void _openInvitations(BuildContext context) {
    if (!_repository.isCurrent ||
        _intelligence.capabilities?.canManageInvitations != true) {
      return;
    }

    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (_) => FractionallySizedBox(
        heightFactor: .86,
        child: ListenableBuilder(
          listenable: _intelligence,
          builder: (context, _) {
            if (!_repository.isCurrent ||
                _intelligence.capabilities?.canManageInvitations != true) {
              return const Center(child: Text('Invitation access restricted.'));
            }

            return MeetingInvitationsPanel(
              meetingId: _meeting.id,
              repository: _repository,
            );
          },
        ),
      ),
    );
  }

  void _openParticipants(BuildContext context) {
    if (!_repository.isCurrent || _revoked || !_connected) {
      return;
    }

    showModalBottomSheet<void>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => FractionallySizedBox(
        heightFactor: .82,
        child: MeetingParticipantsPanel(
          meetingId: _meeting.id,
          room: _room,
          repository: _repository,
          intelligence: _intelligence,
        ),
      ),
    );
  }

  void _openIntelligence(BuildContext context) {
    if (!_repository.isCurrent ||
        (!_intelligence.canReadTranscript && !_intelligence.canUseCopilot)) {
      return;
    }

    if (MediaQuery.sizeOf(context).width >= 1000) {
      _change(() => _showIntelligence = !_showIntelligence);
      return;
    }

    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (sheetContext) => Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.viewInsetsOf(sheetContext).bottom,
        ),
        child: FractionallySizedBox(
          heightFactor: .86,
          child: MeetingIntelligencePanel(controller: _intelligence),
        ),
      ),
    );
  }

  Future<void> _confirmEnd(BuildContext context) async {
    final confirmed = await showDialog<bool>(
      context: context,
      useRootNavigator: false,
      builder: (dialogContext) => AlertDialog(
        title: const Text('End meeting for everyone?'),
        content: const Text('All participants will be disconnected.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Keep meeting'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('End meeting'),
          ),
        ],
      ),
    );

    if (_alive &&
        confirmed == true &&
        !_closing &&
        !_revoked &&
        _repository.isCurrent &&
        _meeting.isHost &&
        PermissionRuntime.instance.cubit.allows(
          'Meetings.ManageLiveSessions',
        )) {
      await _leave(end: true);
    }
  }

  Widget _callView(BuildContext context, VoidCallback minimize) {
    final participants = <lk.Participant>[
      if (_room.localParticipant case final local?) local,
      ..._room.remoteParticipants.values,
    ];

    return Scaffold(
      backgroundColor: Theme.of(context).colorScheme.surface,
      appBar: AppBar(
        toolbarHeight: MediaQuery.textScalerOf(context)
            .scale(64)
            .clamp(64.0, 112.0)
            .toDouble(),
        leading: IconButton(
          tooltip: 'Minimize meeting',
          onPressed: minimize,
          icon: const Icon(Icons.keyboard_arrow_down_rounded),
        ),
        titleSpacing: 0,
        title: Padding(
          padding: const EdgeInsets.only(right: 16),
          child: MeetingCallHeader(
            connectedDuration: _lifecycle.connectedDuration,
            title: _connectionPhase == MeetingConnectionPhase.restricted
                ? 'Live meeting'
                : _meeting.title,
            phase: _connectionPhase,
            startedAt: _meeting.startedAtUtc,
            endedAt: _meeting.endedAtUtc,
          ),
        ),
      ),
      body: SafeArea(
        child: Column(
          children: [
            if (_connectionPhase == MeetingConnectionPhase.connected)
              Material(
                color: Theme.of(context).colorScheme.surfaceContainer,
                child: SwitchListTile(
                  dense: true,
                  title: const Text('Transcription consent'),
                  value: _consent,
                  onChanged: _consentBusy || _revoked || !_connected
                      ? null
                      : _updateConsent,
                ),
              ),
            if (_error != null &&
                _connectionPhase == MeetingConnectionPhase.connected)
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 4,
                ),
                child: Text(
                  _error!,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                  textAlign: TextAlign.center,
                ),
              ),

            Expanded(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(
                    child: LayoutBuilder(
                      builder: (context, constraints) {
                        if (_localExitRequested) {
                          return Center(
                            child: SingleChildScrollView(
                              padding: const EdgeInsets.all(24),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  if (_closing)
                                    const CircularProgressIndicator()
                                  else
                                    Icon(
                                      Icons.info_outline_rounded,
                                      size: 36,
                                      color: Theme.of(context)
                                          .colorScheme
                                          .onSurfaceVariant,
                                    ),
                                  const SizedBox(height: 20),
                                  Text(
                                    _closing
                                        ? 'Leaving meeting'
                                        : 'Finish leaving',
                                    style: Theme.of(context)
                                        .textTheme
                                        .titleLarge,
                                    textAlign: TextAlign.center,
                                  ),
                                  const SizedBox(height: 12),
                                  Text(
                                    _exitMessage ??
                                        'Closing your meeting connection.',
                                    textAlign: TextAlign.center,
                                  ),
                                ],
                              ),
                            ),
                          );
                        }

                        if (_connectionPhase !=
                                MeetingConnectionPhase.connected ||
                            participants.isEmpty) {
                          return MeetingConnectionView(
                            phase: _connectionPhase,
                            onReturnToLobby: _revoked && !_closing
                                ? _leaveLocally
                                : null,
                            messageOverride:
                                _connectionPhase ==
                                    MeetingConnectionPhase.disconnected
                                ? (_lifecycle.hasPendingDisconnect
                                      ? 'Previous connection is still closing. Leave and join again.'
                                      : _error)
                                : null,
                            onReconnect:
                                _reconciling ||
                                    _closing ||
                                    _sdkReconnecting ||
                                    _lifecycle.hasPendingDisconnect
                                ? null
                                : _rejoin,
                          );
                        }

                        return MeetingParticipantGrid(
                          itemCount: participants.length,
                          focusedIndex: participants.indexWhere(
                            LiveParticipantTile.hasScreenShare,
                          ),
                          itemBuilder: (context, index) => LiveParticipantTile(
                            key: ValueKey(participants[index].identity),
                            participant: participants[index],
                          ),
                        );
                      },
                    ),
                  ),
                  if (_showIntelligence &&
                      _connectionPhase == MeetingConnectionPhase.connected &&
                      !_revoked &&
                      MediaQuery.sizeOf(context).width >= 1000)
                    SizedBox(
                      width: 360,
                      child: Material(
                        child: MeetingIntelligencePanel(
                          controller: _intelligence,
                        ),
                      ),
                    ),
                ],
              ),
            ),
            ListenableBuilder(
              listenable: _intelligence,
              builder: (context, _) {
                final connected =
                    _connectionPhase == MeetingConnectionPhase.connected;

                bool canAct() =>
                    _alive &&
                    !_closing &&
                    !_revoked &&
                    _repository.isCurrent &&
                    _connected &&
                    !_sdkReconnecting;

                VoidCallback guarded(VoidCallback action) {
                  return () {
                    if (canAct()) action();
                  };
                }

                final mediaAvailable = connected && !_mediaBusy && !_closing;

                final canInvite =
                    _intelligence.capabilities?.canManageInvitations == true;

                final canUseJarvis =
                    _intelligence.canUseCopilot ||
                    _intelligence.canReadTranscript;

                final canEnd =
                    _meeting.isHost &&
                    _intelligence.capabilities?.isHost == true &&
                    PermissionRuntime.instance.cubit.allows(
                      'Meetings.ManageLiveSessions',
                    );

                return MeetingControlsBar(
                  connected: connected,
                  closing: _closing,
                  onLeave: _closing ? null : () => _leave(),
                  primaryActions: [
                    MeetingControlAction(
                      icon: _mic ? Icons.mic : Icons.mic_off,
                      label: 'Mic',
                      active: _mic,
                      onPressed: mediaAvailable
                          ? guarded(() {
                              if (!_mediaBusy) {
                                _toggleMedia(camera: false);
                              }
                            })
                          : null,
                    ),
                    MeetingControlAction(
                      icon: _camera ? Icons.videocam : Icons.videocam_off,
                      label: 'Camera',
                      active: _camera,
                      onPressed: mediaAvailable
                          ? guarded(() {
                              if (!_mediaBusy) {
                                _toggleMedia(camera: true);
                              }
                            })
                          : null,
                    ),
                    if (MeetingScreenShareController.supported)
                      MeetingControlAction(
                        icon: _sharing
                            ? Icons.stop_screen_share_outlined
                            : Icons.screen_share_outlined,
                        label: _sharing ? 'Stop share' : 'Share',
                        active: _sharing,
                        onPressed: mediaAvailable
                            ? guarded(() {
                                if (!_mediaBusy) {
                                  _toggleScreenShare();
                                }
                              })
                            : null,
                      ),
                  ],
                  secondaryActions: [
                    MeetingControlAction(
                      icon: Icons.people_outline,
                      label: 'Participants',
                      onPressed: connected
                          ? guarded(() => _openParticipants(context))
                          : null,
                    ),
                    if (!kIsWeb &&
                        (defaultTargetPlatform == TargetPlatform.android ||
                            defaultTargetPlatform == TargetPlatform.iOS))
                      MeetingControlAction(
                        icon: Icons.cameraswitch_outlined,
                        label: 'Switch camera',
                        onPressed: mediaAvailable && _camera
                            ? guarded(() {
                                if (!_mediaBusy && _camera) {
                                  _switchCamera();
                                }
                              })
                            : null,
                      ),
                    if (canInvite)
                      MeetingControlAction(
                        icon: Icons.person_add_alt_1,
                        label: 'Guest invitations',
                        onPressed: guarded(() {
                          if (_intelligence
                                  .capabilities
                                  ?.canManageInvitations ==
                              true) {
                            _openInvitations(context);
                          }
                        }),
                      ),
                  ],
                  onJarvis: connected && canUseJarvis
                      ? guarded(() {
                          if (_intelligence.canUseCopilot ||
                              _intelligence.canReadTranscript) {
                            _openIntelligence(context);
                          }
                        })
                      : null,
                  onEnd: connected && canEnd
                      ? guarded(() {
                          if (_meeting.isHost &&
                              _intelligence.capabilities?.isHost == true &&
                              PermissionRuntime.instance.cubit.allows(
                                'Meetings.ManageLiveSessions',
                              )) {
                            _confirmEnd(context);
                          }
                        })
                      : null,
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}
