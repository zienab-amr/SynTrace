import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:syntrace/features/meetings/data/models/knowledge_source_model.dart';
import '../../../data/knowledge/project_knowledge_repository.dart';

class KnowledgeSourceForm extends StatefulWidget {
  const KnowledgeSourceForm({
    super.key,
    required this.repository,
    required this.onSaved,
    required this.onCancel,
    required this.onAccessLost,
    this.previous,
  });
  final ProjectKnowledgeRepository repository;
  final KnowledgeSourceDetails? previous;
  final VoidCallback onSaved;
  final VoidCallback onCancel;
  final ValueChanged<String> onAccessLost;

  @override
  State<KnowledgeSourceForm> createState() => _KnowledgeSourceFormState();
}

class _KnowledgeSourceFormState extends State<KnowledgeSourceForm> {
  late final _title = TextEditingController(text: widget.previous?.title);
  late final _text = TextEditingController(text: widget.previous?.sourceText);
  final _form = GlobalKey<FormState>();
  PlatformFile? _file;
  bool _busy = false;
  String? _error;

  Future<void> _pick() async {
    if (_busy || !widget.repository.isCurrent) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['pdf', 'txt', 'md'],
        withData: true,
      );
      if (!mounted || !widget.repository.isCurrent) return;
      final file = result?.files.single;
      if (file == null) return;
      if (file.bytes == null || file.size <= 0 || file.size > 5 * 1024 * 1024) {
        setState(() => _error = 'Choose a non-empty file up to 5 MiB.');
        return;
      }
      setState(() => _file = file);
    } catch (_) {
      if (mounted && widget.repository.isCurrent) {
        setState(() => _error = 'Unable to read the selected file.');
      }
    } finally {
      if (mounted && widget.repository.isCurrent) setState(() => _busy = false);
    }
  }

  Future<void> _save() async {
    if (_busy ||
        !widget.repository.isCurrent ||
        !_form.currentState!.validate()) {
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.repository.save(
        previous: widget.previous?.source,
        title: _title.text,
        text: _file == null ? _text.text : null,
        bytes: _file?.bytes,
        filename: _file?.name,
      );
      if (mounted && widget.repository.isCurrent) widget.onSaved();
    } catch (e) {
      if (mounted && widget.repository.isCurrent) {
        if (knowledgeAccessLost(e)) {
          widget.onAccessLost(knowledgeError(e));
        } else {
          setState(() => _error = knowledgeError(e));
        }
      }
    } finally {
      if (mounted && widget.repository.isCurrent) setState(() => _busy = false);
    }
  }

  @override
  void dispose() {
    _title.dispose();
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Form(
    key: _form,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          widget.previous == null ? 'New source' : 'New version',
          style: Theme.of(context).textTheme.titleLarge,
        ),
        const SizedBox(height: 12),
        TextFormField(
          controller: _title,
          enabled: !_busy,
          maxLength: 200,
          decoration: const InputDecoration(labelText: 'Title'),
          validator: (value) =>
              (value?.trim().isEmpty ?? true) ? 'Enter a title' : null,
        ),
        if (_file == null)
          TextFormField(
            controller: _text,
            enabled: !_busy,
            minLines: 5,
            maxLines: 12,
            maxLength: 256000,
            decoration: const InputDecoration(
              labelText: 'Source content',
              alignLabelWithHint: true,
            ),
            validator: (value) => (value?.trim().isEmpty ?? true)
                ? 'Enter text or choose a file'
                : null,
          ),
        if (_file != null)
          ListTile(
            leading: const Icon(Icons.description_outlined),
            title: Text(_file!.name),
            trailing: IconButton(
              tooltip: 'Remove selected file',
              onPressed: _busy ? null : () => setState(() => _file = null),
              icon: const Icon(Icons.close),
            ),
          ),
        OutlinedButton.icon(
          onPressed: _busy ? null : _pick,
          icon: const Icon(Icons.attach_file),
          label: const Text('Choose PDF, TXT or Markdown'),
        ),
        const SizedBox(height: 8),
        const Text(
          'Saving creates a version for extraction and review. It does not publish automatically.',
        ),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Text(_error!),
          ),
        if (_busy) const LinearProgressIndicator(),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          alignment: WrapAlignment.end,
          children: [
            TextButton(
              onPressed: _busy ? null : widget.onCancel,
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: _busy ? null : _save,
              child: const Text('Save source'),
            ),
          ],
        ),
      ],
    ),
  );
}
