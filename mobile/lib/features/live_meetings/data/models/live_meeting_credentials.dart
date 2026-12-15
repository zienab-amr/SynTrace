import 'live_meeting_room.dart';

/// Credentials are held in memory only.
class LiveMeetingCredentials {
  const LiveMeetingCredentials({
    required this.meetingId,
    required this.participantId,
    required this.participantIdentity,
    required this.displayName,
    required this.isHost,
    required this.transcriptionConsent,
    required this.serverUrl,
    required this.participantToken,
    required this.expiresAt,
  });

  final String meetingId;
  final String participantId;
  final String participantIdentity;
  final String displayName;
  final bool isHost;
  final bool transcriptionConsent;
  final String serverUrl;
  final String participantToken;
  final DateTime expiresAt;

  bool get isExpired => !expiresAt.isAfter(DateTime.now().toUtc());

  factory LiveMeetingCredentials.fromJson(Map json) {
    final url = requiredMeetingString(json, 'serverUrl');
    final uri = Uri.tryParse(url);

    if (uri == null ||
        uri.scheme != 'wss' ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty) {
      throw const FormatException('Invalid secure LiveKit server URL.');
    }

    return LiveMeetingCredentials(
      meetingId: requiredMeetingString(json, 'meetingId'),
      participantId: requiredMeetingString(json, 'participantId'),
      participantIdentity: requiredMeetingString(json, 'participantIdentity'),
      displayName: requiredMeetingString(json, 'displayName'),
      isHost: requiredMeetingBool(json, 'isHost'),
      transcriptionConsent: requiredMeetingBool(json, 'transcriptionConsent'),
      serverUrl: url,
      participantToken: requiredMeetingString(json, 'participantToken'),
      expiresAt:
          meetingDate(json['expiresAt']) ??
          (throw const FormatException('Missing token expiry.')),
    );
  }
}
