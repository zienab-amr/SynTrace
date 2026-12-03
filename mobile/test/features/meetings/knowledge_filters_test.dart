import 'package:flutter_test/flutter_test.dart';
import 'package:syntrace/features/meetings/data/models/knowledge_source_model.dart';

void main() {
  KnowledgeSourceSummary meeting({
    DateTime? date,
    KnowledgeMeetingMode? mode,
    KnowledgeMeetingSourceType? source,
    KnowledgeSourceStatus status = KnowledgeSourceStatus.processing,
  }) => KnowledgeSourceSummary(
    id: 'note',
    clientId: 'client',
    kind: KnowledgeSourceKind.meetingNotes,
    title: 'Meeting',
    version: 1,
    status: status,
    meetingAt: date,
    meetingMode: mode,
    meetingSourceType: source,
  );
  test('empty filters accept legacy meeting metadata', () {
    const filters = MeetingListFilters();
    expect(filters.isActive, isFalse);
    expect(filters.matches(meeting()), isTrue);
  });
  test('mode, source and status are independent and combined', () {
    const filters = MeetingListFilters(
      status: KnowledgeSourceStatus.processing,
      mode: KnowledgeMeetingMode.inPerson,
      sourceType: KnowledgeMeetingSourceType.transcript,
    );
    expect(
      filters.matches(
        meeting(
          mode: KnowledgeMeetingMode.inPerson,
          source: KnowledgeMeetingSourceType.transcript,
        ),
      ),
      isTrue,
    );
    expect(
      filters.matches(
        meeting(
          mode: KnowledgeMeetingMode.online,
          source: KnowledgeMeetingSourceType.transcript,
        ),
      ),
      isFalse,
    );
    expect(
      filters.matches(
        meeting(
          mode: KnowledgeMeetingMode.inPerson,
          source: KnowledgeMeetingSourceType.manualNotes,
        ),
      ),
      isFalse,
    );
    expect(
      filters.matches(
        meeting(
          mode: KnowledgeMeetingMode.inPerson,
          source: KnowledgeMeetingSourceType.transcript,
          status: KnowledgeSourceStatus.published,
        ),
      ),
      isFalse,
    );
  });
  test('date range includes start but excludes end and unspecified dates', () {
    final start = DateTime.utc(2026, 11, 30);
    final end = DateTime.utc(2026, 12, 1);
    final filters = MeetingListFilters(from: start, toExclusive: end);
    expect(filters.matches(meeting(date: start)), isTrue);
    expect(
      filters.matches(meeting(date: end.subtract(const Duration(seconds: 1)))),
      isTrue,
    );
    expect(filters.matches(meeting(date: end)), isFalse);
    expect(filters.matches(meeting()), isFalse);
  });
  test('filter equality distinguishes different selections', () {
    expect(
      const MeetingListFilters(mode: KnowledgeMeetingMode.online),
      const MeetingListFilters(mode: KnowledgeMeetingMode.online),
    );
    expect(
      const MeetingListFilters(mode: KnowledgeMeetingMode.online),
      isNot(const MeetingListFilters()),
    );
  });
  test(
    'version request sends expected version and meeting metadata, not source scope',
    () {
      final json = AddKnowledgeVersionRequest(
        expectedVersion: 2,
        title: ' Update ',
        text: 'Notes',
        meetingMode: KnowledgeMeetingMode.inPerson,
        meetingSourceType: KnowledgeMeetingSourceType.transcript,
        meetingAt: DateTime.utc(2026, 11, 30),
      ).toJson();
      expect(json['expectedVersion'], 2);
      expect(json['title'], 'Update');
      expect(json['meetingMode'], 'InPerson');
      expect(json['meetingSourceType'], 'Transcript');
      expect(json['meetingAt'], '2026-11-30T00:00:00.000Z');
      expect(json.containsKey('clientId'), isFalse);
      expect(json.containsKey('projectId'), isFalse);
    },
  );
}
