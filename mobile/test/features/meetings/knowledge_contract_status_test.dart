import 'package:flutter_test/flutter_test.dart';
import 'package:syntrace/features/meetings/data/models/knowledge_source_model.dart';

void main() {
  Map<String, dynamic> summary() => {
    'id': 'source',
    'clientId': 'client',
    'kind': 'MeetingNotes',
    'title': 'Test',
    'version': 1,
    'status': 'Processing',
  };

  test('pending and processing both keep polling', () {
    expect(
      KnowledgeSourceStatus.fromJson('PendingExtraction').isProcessing,
      isTrue,
    );
    expect(
      KnowledgeSourceStatus.fromJson('Processing'),
      KnowledgeSourceStatus.processing,
    );
    expect(KnowledgeSourceStatus.processing.isProcessing, isTrue);
    expect(KnowledgeSourceStatus.awaitingReview.isProcessing, isFalse);
    expect(KnowledgeSourceStatus.extractionFailed.canRetry, isTrue);
  });

  test('summary reads meeting metadata', () {
    final value = KnowledgeSourceSummary.fromJson({
      ...summary(),
      'meetingMode': 'Online',
      'meetingSourceType': 'ManualNotes',
      'meetingAt': '2026-11-30T10:00:00Z',
    });
    expect(value.meetingMode, KnowledgeMeetingMode.online);
    expect(value.meetingSourceType, KnowledgeMeetingSourceType.manualNotes);
    expect(value.meetingAt, DateTime.utc(2026, 11, 30, 10));
  });

  test('legacy metadata remains unspecified', () {
    final value = KnowledgeSourceSummary.fromJson(summary());
    expect(value.meetingMode, isNull);
    expect(value.meetingSourceType, isNull);
    expect(value.meetingAt, isNull);
    expect(KnowledgeMeetingSourceType.fromJson('future-type'), isNull);
  });

  test('details reads live transcript and rate limited failure', () {
    final value = KnowledgeSourceDetails.fromJson({
      'source': {...summary(), 'status': 'ExtractionFailed'},
      'meetingSourceType': 'LiveTranscript',
      'failureCode': 'RateLimited',
    });
    expect(value.meetingSourceType, KnowledgeMeetingSourceType.liveTranscript);
    expect(value.extractionFailureMessage, contains('rate limited'));
  });

  test('request source type independent of meeting mode', () {
    final value = CreateKnowledgeSourceRequest(
      clientId: 'client',
      title: 'Test',
      meetingMode: KnowledgeMeetingMode.inPerson,
      meetingSourceType: KnowledgeMeetingSourceType.transcript,
    );
    expect(value.toJson()['meetingMode'], 'InPerson');
    expect(value.toJson()['meetingSourceType'], 'Transcript');
  });
}
