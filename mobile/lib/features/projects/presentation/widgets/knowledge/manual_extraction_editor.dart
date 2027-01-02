import 'package:material_ui/material_ui.dart';
import 'package:syntrace/features/meetings/data/models/knowledge_source_model.dart';
import '../../../data/knowledge/manual_extraction_policy.dart';

class ManualExtractionEditor extends StatefulWidget {
  const ManualExtractionEditor({
    super.key,
    required this.details,
    required this.busy,
    required this.onSubmit,
    required this.onCancel,
    this.error,
  });
  final KnowledgeSourceDetails details;
  final bool busy;
  final String? error;
  final void Function(List<ManualEvidenceInput>, String?) onSubmit;
  final VoidCallback onCancel;
  @override
  State<ManualExtractionEditor> createState() => _ManualExtractionEditorState();
}

class _EvidenceDraft {
  KnowledgeEvidenceKind kind = KnowledgeEvidenceKind.requirement;
  final text = TextEditingController();
  final quote = TextEditingController();
  void dispose() {
    text.dispose();
    quote.dispose();
  }

  ManualEvidenceInput get input =>
      ManualEvidenceInput(kind: kind, text: text.text, quote: quote.text);
}

class _ManualExtractionEditorState extends State<ManualExtractionEditor> {
  final _drafts = <_EvidenceDraft>[_EvidenceDraft()];
  final _transcript = TextEditingController();
  String? _validation;
  @override
  void dispose() {
    for (final draft in _drafts) {
      draft.dispose();
    }
    _transcript.dispose();
    super.dispose();
  }

  void _submit() {
    if (widget.busy) return;
    final inputs = _drafts.map((draft) => draft.input).toList(growable: false);
    final transcript = ManualExtractionPolicy.needsTranscript(widget.details)
        ? _transcript.text
        : null;
    try {
      ManualExtractionPolicy.body(
        widget.details,
        inputs,
        transcript: transcript,
      );
    } on FormatException catch (e) {
      setState(() => _validation = e.message);
      return;
    }
    setState(() => _validation = null);
    widget.onSubmit(inputs, transcript);
  }

  @override
  Widget build(BuildContext context) {
    final needsTranscript = ManualExtractionPolicy.needsTranscript(
      widget.details,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: widget.busy ? null : widget.onCancel,
            icon: const Icon(Icons.arrow_back),
            label: const Text('Cancel manual extraction'),
          ),
        ),
        Text(
          'Manual extraction',
          style: Theme.of(context).textTheme.titleLarge,
        ),
        Text(widget.details.title),
        const Text(
          'Submit source-backed evidence for review. This does not publish it.',
        ),
        if (needsTranscript)
          TextField(
            controller: _transcript,
            enabled: !widget.busy,
            maxLines: 8,
            maxLength: 256000,
            decoration: const InputDecoration(labelText: 'PDF transcript'),
          )
        else if (widget.details.sourceText != null)
          ExpansionTile(
            title: const Text('Saved source text'),
            children: [SelectableText(widget.details.sourceText!)],
          ),
        for (final draft in _drafts)
          Card(
            key: ObjectKey(draft),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  DropdownButton<KnowledgeEvidenceKind>(
                    isExpanded: true,
                    value: draft.kind,
                    items: [
                      for (final kind in KnowledgeEvidenceKind.values)
                        if (kind != KnowledgeEvidenceKind.unknown)
                          DropdownMenuItem(
                            value: kind,
                            child: Text(kind.label),
                          ),
                    ],
                    onChanged: widget.busy
                        ? null
                        : (value) {
                            if (value != null) {
                              setState(() => draft.kind = value);
                            }
                          },
                  ),
                  TextField(
                    controller: draft.text,
                    enabled: !widget.busy,
                    maxLength: 2000,
                    maxLines: 3,
                    decoration: const InputDecoration(
                      labelText: 'Evidence summary',
                    ),
                  ),
                  TextField(
                    controller: draft.quote,
                    enabled: !widget.busy,
                    maxLength: 4000,
                    maxLines: 4,
                    decoration: const InputDecoration(
                      labelText: 'Exact source quote',
                    ),
                  ),
                  if (_drafts.length > 1)
                    TextButton(
                      onPressed: widget.busy
                          ? null
                          : () {
                              setState(() => _drafts.remove(draft));
                              WidgetsBinding.instance.addPostFrameCallback(
                                (_) => draft.dispose(),
                              );
                            },
                      child: const Text('Remove item'),
                    ),
                ],
              ),
            ),
          ),
        OutlinedButton(
          onPressed: widget.busy || _drafts.length >= 100
              ? null
              : () => setState(() => _drafts.add(_EvidenceDraft())),
          child: const Text('Add evidence item'),
        ),
        if (_validation != null)
          Text(
            _validation!,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        if (widget.error != null)
          Text(
            widget.error!,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        if (widget.busy) const LinearProgressIndicator(),
        FilledButton(
          onPressed: widget.busy ? null : _submit,
          child: const Text('Submit for review'),
        ),
      ],
    );
  }
}
