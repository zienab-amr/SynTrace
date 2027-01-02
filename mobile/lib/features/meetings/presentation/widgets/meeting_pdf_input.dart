import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

const maxMeetingPdfBytes = 10 * 1024 * 1024;

enum MeetingPdfKind {
  clientDocument('client_document', 'Client document'),
  transcript('transcript', 'Meeting transcript');

  const MeetingPdfKind(this.value, this.label);
  final String value;
  final String label;
}

Future<Uint8List> readMeetingPdf(Stream<List<int>> stream, int size) async {
  const error = FormatException('Choose a valid PDF up to 10 MiB.');
  if (size < 5 || size > maxMeetingPdfBytes) throw error;
  final buffer = BytesBuilder(copy: false);
  await for (final chunk in stream) {
    if (buffer.length + chunk.length > size) throw error;
    buffer.add(chunk);
  }
  final bytes = buffer.takeBytes();
  if (bytes.length != size || String.fromCharCodes(bytes, 0, 5) != '%PDF-') {
    throw error;
  }
  return bytes;
}

class MeetingPdfInput extends StatelessWidget {
  const MeetingPdfInput({
    super.key,
    required this.kind,
    required this.fileName,
    required this.onChange,
    required this.onPick,
    required this.onRemove,
    required this.busy,
  });

  final MeetingPdfKind kind;
  final String? fileName;
  final ValueChanged<MeetingPdfKind> onChange;
  final VoidCallback onPick;
  final VoidCallback onRemove;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card.outlined(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('What’s in the PDF?', style: theme.textTheme.titleMedium),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              children: [
                for (final option in MeetingPdfKind.values)
                  ChoiceChip(
                    label: Text(option.label),
                    selected: option == kind,
                    onSelected: busy ? null : (_) => onChange(option),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              kind == MeetingPdfKind.transcript
                  ? 'Review decisions, actions and questions from the conversation.'
                  : 'Review requirements, scope and open questions from a brief, BRD or SRS.',
            ),
            const SizedBox(height: 12),
            if (fileName != null)
              Row(
                children: [
                  Icon(
                    Icons.picture_as_pdf_outlined,
                    color: theme.colorScheme.primary,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      fileName!,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  IconButton(
                    tooltip: 'Remove PDF',
                    onPressed: busy ? null : onRemove,
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
            OutlinedButton.icon(
              onPressed: busy ? null : onPick,
              icon: const Icon(Icons.attach_file),
              label: Text(fileName == null ? 'Choose PDF' : 'Replace PDF'),
            ),
            const SizedBox(height: 8),
            Text(
              'Up to 10 MiB and 100 pages, including up to 12 scanned pages. '
              'Arabic and English scans use OCR. Check the extracted text before approval.',
              style: theme.textTheme.bodySmall,
            ),
          ],
        ),
      ),
    );
  }
}

class MeetingPdfSummary extends StatelessWidget {
  const MeetingPdfSummary(this.source, {super.key});
  final Map<String, dynamic> source;

  @override
  Widget build(BuildContext context) {
    final scans = (source['ocrPages'] as List? ?? const []).join(', ');
    final empty = (source['unreadablePages'] as List? ?? const []).join(', ');
    return Card.outlined(
      child: ListTile(
        leading: const Icon(Icons.picture_as_pdf_outlined),
        title: Text(
          source['pdfKind'] == 'transcript'
              ? 'Meeting transcript PDF'
              : 'Client document PDF',
        ),
        subtitle: Text(
          [
            if (source['pageCount'] != null) 'Pages: ${source['pageCount']}',
            if (scans.isNotEmpty)
              'Check OCR against the original on pages $scans.',
            if (empty.isNotEmpty)
              'Blank or unreadable pages: $empty. Check for missing content.',
          ].join('\n'),
        ),
      ),
    );
  }
}

class MeetingPdfProgress extends StatelessWidget {
  const MeetingPdfProgress({
    super.key,
    required this.percent,
    required this.onCancel,
  });
  final int? percent;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    final sent = percent == 100;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        LinearProgressIndicator(
          value: sent
              ? null
              : percent == null
              ? null
              : percent! / 100,
        ),
        const SizedBox(height: 8),
        Text(
          sent
              ? 'Upload sent. Waiting for the server…'
              : percent == null
              ? 'Preparing PDF…'
              : 'Uploading PDF • $percent%',
        ),
        if (!sent)
          TextButton(onPressed: onCancel, child: const Text('Cancel upload')),
      ],
    );
  }
}
