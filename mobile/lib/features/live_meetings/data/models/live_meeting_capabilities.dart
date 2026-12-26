import 'live_meeting_room.dart';

class LiveMeetingCapabilities {
  const LiveMeetingCapabilities({
    required this.isHost,
    required this.canJoin,
    required this.canManageParticipants,
    required this.canManageInvitations,
    required this.canUseCopilot,
    required this.canReadTranscript,
  });

  final bool isHost;
  final bool canJoin;
  final bool canManageParticipants;
  final bool canManageInvitations;
  final bool canUseCopilot;
  final bool canReadTranscript;

  factory LiveMeetingCapabilities.fromJson(Map json) => LiveMeetingCapabilities(
    isHost: requiredMeetingBool(json, 'isHost'),
    canJoin: requiredMeetingBool(json, 'canJoin'),
    canManageParticipants: requiredMeetingBool(json, 'canManageParticipants'),
    canManageInvitations: requiredMeetingBool(json, 'canManageInvitations'),
    canUseCopilot: requiredMeetingBool(json, 'canUseCopilot'),
    canReadTranscript: requiredMeetingBool(json, 'canReadTranscript'),
  );
}
