import 'package:flutter_test/flutter_test.dart';
import 'package:syntrace/features/live_meetings/data/models/meeting_finalization_state.dart';
import 'package:syntrace/features/live_meetings/data/models/meeting_guest_link.dart';

Map<String, dynamic> payload({
  String processing = 'Completed',
  String room = 'Ended',
  int sequence = 10,
  String? source,
}) => {
  'meetingId': 'room-1',
  'meetingStatus': room,
  'processingStatus': processing,
  'transcriptSequence': sequence,
  'captureIncomplete': false,
  'analysisSourceId': source,
  'isBusy': processing == 'Finalizing',
};
void main() {
  test('ended room does not imply finished analysis', () {
    final state = MeetingFinalizationState.fromJson(
      payload(processing: 'Finalizing', source: 'source-1'),
      'room-1',
    );
    expect(state.ready, isFalse);
    expect(state.shouldPoll, isTrue);
    expect(state.isBusy, isTrue);
  });
  test('poll through Copilot reconciliation without opening review', () {
    final waiting = MeetingFinalizationState.fromJson(
      payload(processing: 'Finalizing')
        ..['isBusy'] = true
        ..['captureIncomplete'] = true,
      'room-1',
    );
    expect(waiting.shouldPoll, isTrue);
    expect(waiting.failed, isFalse);
    expect(waiting.ready, isFalse);
    expect(waiting.captureIncomplete, isTrue);

    final recovered = MeetingFinalizationState.fromJson(
      payload(source: 'source-1')..['captureIncomplete'] = true,
      'room-1',
    );
    expect(recovered.shouldPoll, isFalse);
    expect(recovered.ready, isTrue);
    expect(recovered.captureIncomplete, isTrue);
  });
  test('completed analysis with source is ready', () {
    final state = MeetingFinalizationState.fromJson(
      payload(source: 'source-1'),
      'room-1',
    );
    expect(state.ready, isTrue);
    expect(state.shouldPoll, isFalse);
  });
  test('completed without any transcript is distinguished', () {
    final state = MeetingFinalizationState.fromJson(
      payload(sequence: 0),
      'room-1',
    );
    expect(state.noTranscript, isTrue);
    expect(state.ready, isFalse);
  });
  test('hidden source does not imply lost transcript', () {
    final state = MeetingFinalizationState.fromJson(payload(), 'room-1');
    expect(state.noTranscript, isFalse);
    expect(state.ready, isFalse);
  });
  test('failed analysis cannot expose review even with source', () {
    final state = MeetingFinalizationState.fromJson(
      payload(processing: 'Failed', source: 'source-1'),
      'room-1',
    );
    expect(state.failed, isTrue);
    expect(state.ready, isFalse);
  });
  test(
    'wrong meeting rejected',
    () => expect(
      () => MeetingFinalizationState.fromJson(payload(), 'other'),
      throwsFormatException,
    ),
  );
  test(
    'negative sequence rejected',
    () => expect(
      () => MeetingFinalizationState.fromJson(payload(sequence: -1), 'room-1'),
      throwsFormatException,
    ),
  );
  test(
    'capture warning preserved',
    () => expect(
      MeetingFinalizationState.fromJson(
        payload()..['captureIncomplete'] = true,
        'room-1',
      ).captureIncomplete,
      isTrue,
    ),
  );
  test(
    'missing capture flag rejected',
    () => expect(
      () => MeetingFinalizationState.fromJson(
        payload()..remove('captureIncomplete'),
        'room-1',
      ),
      throwsFormatException,
    ),
  );
  test(
    'active meeting is not review ready',
    () => expect(
      MeetingFinalizationState.fromJson(
        payload(room: 'Active', source: 'source-1'),
        'room-1',
      ).ready,
      isFalse,
    ),
  );
  test('guest URL keeps token in fragment', () {
    final token = List.filled(64, 'a').join();
    final url = Uri.parse(
      MeetingGuestLink.build(
        MeetingGuestLink.parseOrigin('https://example.test/')!,
        token,
      ),
    );
    expect(url.path, '/web/meeting/join');
    expect(url.hasQuery, isFalse);
    expect(url.fragment, 'token=$token');
  });
  test('reject invalid origin variants', () {
    for (final value in [
      'http://example.test',
      'https://example.test/web',
      'https://user@example.test',
      'https://example.test?q=x',
      'https://example.test/#token=x',
    ]) {
      expect(MeetingGuestLink.parseOrigin(value), isNull);
    }
  });
  test(
    'reject malformed invite token',
    () => expect(
      () => MeetingGuestLink.build(Uri.parse('https://example.test'), 'bad'),
      throwsFormatException,
    ),
  );
}
