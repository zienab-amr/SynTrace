import 'package:flutter_test/flutter_test.dart';
import 'package:syntrace/features/meetings/data/models/knowledge_source_model.dart';
import 'package:syntrace/features/projects/data/knowledge/manual_extraction_policy.dart';

void main() {
  KnowledgeSourceDetails details(
    KnowledgeSourceStatus status, {
    String? text = 'Exact source quote.',
    String? file,
  }) => KnowledgeSourceDetails(
    source: KnowledgeSourceSummary(
      id: 's',
      clientId: 'c',
      projectId: 'p',
      kind: KnowledgeSourceKind.documentation,
      title: 'Document',
      version: 1,
      status: status,
    ),
    sourceText: text,
    fileName: file,
  );
  const input = ManualEvidenceInput(
    kind: KnowledgeEvidenceKind.requirement,
    text: 'Summary',
    quote: 'Exact source quote.',
  );
  final grants = {
    'Projects.Read',
    'Documentation.ReadPending',
    'Documentation.Edit',
  };
  final pending = details(KnowledgeSourceStatus.pendingExtraction);
  test('manual extraction requires edit and pending read', () {
    expect(
      ManualExtractionPolicy.canSubmit(pending.source, grants.contains),
      isTrue,
    );
    expect(
      ManualExtractionPolicy.canSubmit(
        pending.source,
        {'Projects.Read', 'Documentation.ReadPending'}.contains,
      ),
      isFalse,
    );
  });
  test('only pending or failed source supports manual extraction', () {
    for (final status in KnowledgeSourceStatus.values) {
      expect(
        ManualExtractionPolicy.canSubmit(
          details(status).source,
          grants.contains,
        ),
        status == KnowledgeSourceStatus.pendingExtraction ||
            status == KnowledgeSourceStatus.extractionFailed,
      );
    }
  });
  test('text uses saved transcript and emits only evidence', () {
    expect(ManualExtractionPolicy.body(pending, [input]), {
      'items': [
        {
          'kind': 'Requirement',
          'text': 'Summary',
          'quote': 'Exact source quote.',
        },
      ],
    });
    expect(
      () =>
          ManualExtractionPolicy.body(pending, [input], transcript: 'Changed'),
      throwsFormatException,
    );
  });
  test('quote must be exact and nonempty', () {
    for (final quote in ['exact source quote.', '', 'missing']) {
      expect(
        () => ManualExtractionPolicy.body(pending, [
          ManualEvidenceInput(
            kind: KnowledgeEvidenceKind.requirement,
            text: 'Summary',
            quote: quote,
          ),
        ]),
        throwsFormatException,
      );
    }
  });
  test('reject duplicate, empty and oversized lists', () {
    expect(
      () => ManualExtractionPolicy.body(pending, [input, input]),
      throwsFormatException,
    );
    expect(
      () => ManualExtractionPolicy.body(pending, []),
      throwsFormatException,
    );
    expect(
      () => ManualExtractionPolicy.body(pending, List.filled(101, input)),
      throwsFormatException,
    );
  });
  test('PDF without saved text needs explicit transcript', () {
    final pdf = details(
      KnowledgeSourceStatus.extractionFailed,
      text: null,
      file: 'source.PDF',
    );
    expect(ManualExtractionPolicy.needsTranscript(pdf), isTrue);
    expect(
      () => ManualExtractionPolicy.body(pdf, [input]),
      throwsFormatException,
    );
    expect(
      ManualExtractionPolicy.body(pdf, [
        input,
      ], transcript: 'Exact source quote.')['extractedText'],
      'Exact source quote.',
    );
  });
  test('unknown kind and missing text fail closed', () {
    expect(
      () => ManualExtractionPolicy.body(pending, [
        const ManualEvidenceInput(
          kind: KnowledgeEvidenceKind.unknown,
          text: 'Summary',
          quote: 'Exact source quote.',
        ),
      ]),
      throwsFormatException,
    );
    expect(
      () => ManualExtractionPolicy.body(
        details(KnowledgeSourceStatus.pendingExtraction, text: null),
        [input],
      ),
      throwsFormatException,
    );
  });
}
