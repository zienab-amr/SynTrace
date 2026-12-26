import 'package:syntrace/features/meetings/data/models/knowledge_source_model.dart';
import 'project_knowledge_policy.dart';

class ManualEvidenceInput {
  const ManualEvidenceInput({
    required this.kind,
    required this.text,
    required this.quote,
  });
  final KnowledgeEvidenceKind kind;
  final String text;
  final String quote;
}

class ManualExtractionPolicy {
  ManualExtractionPolicy._();
  static bool canSubmit(
    KnowledgeSourceSummary source,
    bool Function(String) allows, {
    bool isCompanyAdmin = false,
  }) =>
      (source.status == KnowledgeSourceStatus.pendingExtraction ||
          source.status == KnowledgeSourceStatus.extractionFailed) &&
      ProjectKnowledgePolicy.canEdit(
        source,
        allows,
        isCompanyAdmin: isCompanyAdmin,
      );

  static bool needsTranscript(KnowledgeSourceDetails details) =>
      (details.sourceText == null || details.sourceText!.trim().isEmpty) &&
      (details.fileName?.toLowerCase().endsWith('.pdf') ?? false);

  static Map<String, dynamic> body(
    KnowledgeSourceDetails details,
    List<ManualEvidenceInput> inputs, {
    String? transcript,
  }) {
    final needsText = needsTranscript(details);
    final sourceText = needsText ? transcript : details.sourceText;
    if (sourceText == null ||
        sourceText.trim().isEmpty ||
        sourceText.length > 256000 ||
        (!needsText && transcript != null)) {
      throw const FormatException(
        'Provide a valid source transcript (up to 256,000 characters).',
      );
    }
    if (inputs.isEmpty || inputs.length > 100) {
      throw const FormatException('Provide between 1 and 100 evidence items.');
    }
    final items = <Map<String, dynamic>>[];
    final seen = <(KnowledgeEvidenceKind, String, String)>{};
    for (final input in inputs) {
      final text = input.text.trim();
      if (input.kind == KnowledgeEvidenceKind.unknown ||
          text.isEmpty ||
          text.length > 2000 ||
          input.quote.trim().isEmpty ||
          input.quote.length > 4000) {
        throw const FormatException(
          'Each item needs a kind, summary and verbatim quote.',
        );
      }
      if (!sourceText.contains(input.quote)) {
        throw const FormatException(
          'Every quote must occur verbatim in the source transcript.',
        );
      }
      if (!seen.add((input.kind, text, input.quote))) {
        throw const FormatException(
          'Duplicate evidence items are not allowed.',
        );
      }
      items.add({'kind': input.kind.value, 'text': text, 'quote': input.quote});
    }
    return {'items': items, if (needsText) 'extractedText': sourceText};
  }
}
