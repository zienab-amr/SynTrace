import 'package:flutter_test/flutter_test.dart';
import 'package:syntrace/features/live_meetings/data/models/live_meeting_room.dart';
import 'package:syntrace/features/live_meetings/data/models/live_meeting_capabilities.dart';
import 'package:syntrace/features/live_meetings/data/models/live_meeting_credentials.dart';

Map<String, dynamic> roomJson({String status = 'Created', bool host = true}) =>
    {
      'id': 'meeting-1',
      'projectId': 'project-1',
      'title': 'Client requirements',
      'hostEmployeeId': 'employee-1',
      'isHost': host,
      'status': status,
      'processingStatus': 'NotStarted',
      'createdAtUtc': '2026-12-08T19:00:00Z',
      'startedAtUtc': null,
      'endedAtUtc': null,
    };

Map<String, dynamic> credentialsJson() => {
  'meetingId': 'meeting-1',
  'participantId': 'participant-1',
  'participantIdentity': 'employee-1',
  'displayName': 'Employee',
  'isHost': true,
  'transcriptionConsent': false,
  'serverUrl': 'wss://example.livekit.cloud',
  'participantToken': 'test-token',
  'expiresAt': '2099-12-08T21:30:00Z',
};

void main() {
  group('Live meeting room contract', () {
    for (final status in LiveMeetingStatus.values) {
      test('parses ${status.name}', () {
        final room = LiveMeetingRoom.fromJson(roomJson(status: status.name));

        expect(room.status, status);
      });
    }

    test('host can start a created meeting', () {
      final room = LiveMeetingRoom.fromJson(roomJson());

      expect(room.canStart, isTrue);
      expect(room.canCancel, isTrue);
    });

    test('non-host cannot start or cancel', () {
      final room = LiveMeetingRoom.fromJson(roomJson(host: false));

      expect(room.canStart, isFalse);
      expect(room.canCancel, isFalse);
    });

    test('active meeting cannot start again', () {
      final room = LiveMeetingRoom.fromJson(roomJson(status: 'Active'));

      expect(room.canStart, isFalse);
      expect(room.isActive, isTrue);
    });

    test('ended meeting is terminal', () {
      final room = LiveMeetingRoom.fromJson(roomJson(status: 'Ended'));

      expect(room.isTerminal, isTrue);
      expect(room.isActive, isFalse);
    });

    test('unknown status is rejected', () {
      expect(
        () => LiveMeetingRoom.fromJson(roomJson(status: 'Unknown')),
        throwsFormatException,
      );
    });

    test('missing project identity is rejected', () {
      final json = roomJson()..remove('projectId');

      expect(() => LiveMeetingRoom.fromJson(json), throwsFormatException);
    });

    test('missing host authority is rejected', () {
      final json = roomJson()..remove('isHost');

      expect(() => LiveMeetingRoom.fromJson(json), throwsFormatException);
    });
  });

  group('Private meeting capabilities', () {
    final json = <String, dynamic>{
      'isHost': false,
      'canJoin': true,
      'canManageParticipants': false,
      'canManageInvitations': false,
      'canUseCopilot': false,
      'canReadTranscript': false,
    };

    test('joining does not grant private intelligence', () {
      final caps = LiveMeetingCapabilities.fromJson(json);

      expect(caps.canJoin, isTrue);
      expect(caps.canReadTranscript, isFalse);
      expect(caps.canUseCopilot, isFalse);
      expect(caps.canManageInvitations, isFalse);
    });

    test('missing capability is not inferred', () {
      final incomplete = Map<String, dynamic>.from(json)
        ..remove('canUseCopilot');

      expect(
        () => LiveMeetingCapabilities.fromJson(incomplete),
        throwsFormatException,
      );
    });

    test('string permission values are rejected', () {
      final invalid = Map<String, dynamic>.from(json)
        ..['canUseCopilot'] = 'true';

      expect(
        () => LiveMeetingCapabilities.fromJson(invalid),
        throwsFormatException,
      );
    });
  });

  group('LiveKit credentials', () {
    test('false transcription consent is preserved', () {
      final credentials = LiveMeetingCredentials.fromJson(credentialsJson());

      expect(credentials.transcriptionConsent, isFalse);
      expect(credentials.isExpired, isFalse);
    });

    test('insecure websocket is rejected', () {
      final json = credentialsJson()..['serverUrl'] = 'ws://example.com';

      expect(
        () => LiveMeetingCredentials.fromJson(json),
        throwsFormatException,
      );
    });

    test('missing participant token is rejected', () {
      final json = credentialsJson()..remove('participantToken');

      expect(
        () => LiveMeetingCredentials.fromJson(json),
        throwsFormatException,
      );
    });

    test('expired credentials are detected', () {
      final json = credentialsJson()..['expiresAt'] = '2020-01-01T00:00:00Z';

      final credentials = LiveMeetingCredentials.fromJson(json);

      expect(credentials.isExpired, isTrue);
    });

    test('missing consent cannot default to true', () {
      final json = credentialsJson()..remove('transcriptionConsent');

      expect(
        () => LiveMeetingCredentials.fromJson(json),
        throwsFormatException,
      );
    });
  });
}
