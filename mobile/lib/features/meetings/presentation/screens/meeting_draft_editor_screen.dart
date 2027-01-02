import 'package:syntrace/shared/widgets/layouts/app_page_scaffold.dart';
import 'dart:convert';

import 'package:material_ui/material_ui.dart';

import '../../data/models/meeting_draft_review_request.dart';

class MeetingDraftEditorScreen extends StatefulWidget {
  const MeetingDraftEditorScreen({
    super.key,
    required this.draft,
    required this.revision,
    required this.canEdit,
    required this.canApprove,
    required this.isAllowed,
  });

  final Map<String, dynamic> draft;
  final int revision;
  final bool canEdit;
  final bool canApprove;
  final bool Function() isAllowed;

  @override
  State<MeetingDraftEditorScreen> createState() =>
      _MeetingDraftEditorScreenState();
}

class _MeetingDraftEditorScreenState extends State<MeetingDraftEditorScreen> {
  late final TextEditingController _title;
  late final TextEditingController _description;

  final _acceptance = <TextEditingController>[];
  final _subtasks = <_SubtaskEditor>[];

  final _form = GlobalKey<FormState>();

  late final String _originalTitle;
  late final String _originalDescription;
  late final String _originalAcceptance;
  late final String _originalSubtasks;

  bool _acceptanceChanged = false;
  bool _subtasksChanged = false;

  @override
  void initState() {
    super.initState();

    _title = TextEditingController(
      text: widget.draft['title']?.toString() ?? '',
    );

    _description = TextEditingController(
      text: widget.draft['description']?.toString() ?? '',
    );

    for (final value in widget.draft['acceptance'] as List? ?? const []) {
      if (value is String) {
        _acceptance.add(TextEditingController(text: value));
      }
    }

    for (final value in widget.draft['subtasks'] as List? ?? const []) {
      if (value is Map) {
        _subtasks.add(_SubtaskEditor(value));
      }
    }

    _originalTitle = _title.text;
    _originalDescription = _description.text;
    _originalAcceptance = jsonEncode(_acceptance.map((c) => c.text).toList());
    _originalSubtasks = jsonEncode(_subtasks.map((c) => c.snapshot()).toList());

    _title.addListener(_changed);
    _description.addListener(_changed);
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  bool get _hasEdits =>
      _title.text != _originalTitle ||
      _description.text != _originalDescription ||
      (_acceptanceChanged &&
          jsonEncode(_acceptance.map((c) => c.text).toList()) !=
              _originalAcceptance) ||
      (_subtasksChanged &&
          jsonEncode(_subtasks.map((c) => c.snapshot()).toList()) !=
              _originalSubtasks);

  String? _requiredShort(String? value) {
    final text = value?.trim() ?? '';

    if (text.isEmpty || text.length > 255) {
      return 'Enter 1 to 255 characters';
    }

    return null;
  }

  void _submit(MeetingDraftAction action) {
    if (!widget.isAllowed()) return;

    if (action == MeetingDraftAction.save && (!widget.canEdit || !_hasEdits)) {
      return;
    }

    if (action == MeetingDraftAction.approve &&
        (!widget.canApprove || (_hasEdits && !widget.canEdit))) {
      return;
    }

    if (_hasEdits && !_form.currentState!.validate()) return;

    try {
      final request = MeetingDraftReviewRequest(
        expectedRevision: widget.revision,
        action: action,
        title: _title.text != _originalTitle ? _title.text : null,
        description: _description.text != _originalDescription
            ? _description.text
            : null,
        acceptance:
            _acceptanceChanged &&
                jsonEncode(_acceptance.map((c) => c.text).toList()) !=
                    _originalAcceptance
            ? _acceptance.map((c) => c.text).toList()
            : null,
        subtasks:
            _subtasksChanged &&
                jsonEncode(_subtasks.map((c) => c.snapshot()).toList()) !=
                    _originalSubtasks
            ? _subtasks.map((c) => c.toModel()).toList()
            : null,
      );

      Navigator.pop(context, request);
    } on FormatException catch (error) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(error.message)));
    }
  }

  @override
  void dispose() {
    _title.dispose();
    _description.dispose();

    for (final controller in _acceptance) {
      controller.dispose();
    }

    for (final task in _subtasks) {
      task.dispose();
    }

    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.isAllowed()) {
      return WorkspaceDetailScaffold(
        appBar: AppBar(title: const Text('Draft review')),
        body: const Center(
          child: Text('Meeting review access is unavailable.'),
        ),
      );
    }

    return WorkspaceDetailScaffold(
      appBar: AppBar(title: const Text('Review Jira draft')),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760),
            child: Form(
              key: _form,
              child: ListView(
                keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                padding: EdgeInsets.all(MediaQuery.sizeOf(context).width < 600 ? 14 : 24),
                children: [
                  Text(
                    'Draft revision ${widget.revision}',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 8),
                  const Text(
                    'Review the draft before approval. '
                    'Approval does not publish it to Jira.',
                  ),
                  const SizedBox(height: 20),
                  TextFormField(
                    controller: _title,
                    readOnly: !widget.canEdit,
                    maxLength: 255,
                    validator: _requiredShort,
                    decoration: const InputDecoration(
                      labelText: 'Task title',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: _description,
                    readOnly: !widget.canEdit,
                    maxLength: 4000,
                    minLines: 4,
                    maxLines: 8,
                    decoration: const InputDecoration(
                      labelText: 'Description',
                      alignLabelWithHint: true,
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 16),
                  _sectionHeader(
                    'Acceptance criteria',
                    widget.canEdit && _acceptance.length < 50
                        ? () => setState(() {
                            _acceptanceChanged = true;
                            _acceptance.add(TextEditingController());
                          })
                        : null,
                  ),
                  for (var i = 0; i < _acceptance.length; i++)
                    Padding(
                      key: ObjectKey(_acceptance[i]),
                      padding: const EdgeInsets.only(bottom: 10),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            child: TextFormField(
                              controller: _acceptance[i],
                              readOnly: !widget.canEdit,
                              validator: _requiredShort,
                              onChanged: (_) {
                                _acceptanceChanged = true;
                                _changed();
                              },
                              decoration: InputDecoration(
                                labelText: 'Criterion ${i + 1}',
                                border: const OutlineInputBorder(),
                              ),
                            ),
                          ),
                          if (widget.canEdit)
                            IconButton(
                              tooltip: 'Remove criterion',
                              icon: const Icon(Icons.close),
                              onPressed: () {
                                final removed = _acceptance[i];
                                setState(() {
                                  _acceptanceChanged = true;
                                  _acceptance.removeAt(i);
                                });
                                WidgetsBinding.instance.addPostFrameCallback(
                                  (_) => removed.dispose(),
                                );
                              },
                            ),
                        ],
                      ),
                    ),
                  const SizedBox(height: 16),
                  _sectionHeader(
                    'Subtasks',
                    widget.canEdit && _subtasks.length < 50
                        ? () => setState(() {
                            _subtasksChanged = true;
                            _subtasks.add(_SubtaskEditor({}));
                          })
                        : null,
                  ),
                  for (var i = 0; i < _subtasks.length; i++)
                    Card(
                      key: ObjectKey(_subtasks[i]),
                      child: Padding(
                        padding: const EdgeInsets.all(14),
                        child: Column(
                          children: [
                            Row(
                              children: [
                                Expanded(child: Text('Subtask ${i + 1}')),
                                if (widget.canEdit)
                                  IconButton(
                                    tooltip: 'Remove subtask',
                                    icon: const Icon(Icons.close),
                                    onPressed: () {
                                      final removed = _subtasks[i];
                                      setState(() {
                                        _subtasksChanged = true;
                                        _subtasks.removeAt(i);
                                      });
                                      WidgetsBinding.instance
                                          .addPostFrameCallback(
                                            (_) => removed.dispose(),
                                          );
                                    },
                                  ),
                              ],
                            ),
                            _taskField(
                              _subtasks[i].title,
                              'Title',
                              required: true,
                            ),
                            _taskField(_subtasks[i].tag, 'Tag'),
                            _taskField(_subtasks[i].assignee, 'Assignee'),
                          ],
                        ),
                      ),
                    ),
                  const SizedBox(height: 20),
                ],
              ),
            ),
          ),
        ),
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Wrap(
            alignment: WrapAlignment.end,
            spacing: 10,
            runSpacing: 10,
            children: [
              if (widget.canEdit)
                OutlinedButton.icon(
                  onPressed: _hasEdits
                      ? () => _submit(MeetingDraftAction.save)
                      : null,
                  icon: const Icon(Icons.save_outlined),
                  label: const Text('Save changes'),
                ),
              if (widget.canApprove)
                FilledButton.icon(
                  onPressed: !_hasEdits || widget.canEdit
                      ? () => _submit(MeetingDraftAction.approve)
                      : null,
                  icon: const Icon(Icons.check_circle_outline),
                  label: const Text('Approve draft'),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _sectionHeader(String title, VoidCallback? onAdd) => Row(
    children: [
      Expanded(
        child: Text(title, style: Theme.of(context).textTheme.titleMedium),
      ),
      if (onAdd != null)
        IconButton(
          tooltip: 'Add $title',
          onPressed: onAdd,
          icon: const Icon(Icons.add_circle_outline),
        ),
    ],
  );

  Widget _taskField(
    TextEditingController controller,
    String label, {
    bool required = false,
  }) => Padding(
    padding: const EdgeInsets.only(top: 10),
    child: TextFormField(
      controller: controller,
      readOnly: !widget.canEdit,
      validator: (value) {
        if (required) return _requiredShort(value);
        if ((value?.trim().length ?? 0) > 255) {
          return 'Maximum 255 characters';
        }
        return null;
      },
      onChanged: (_) {
        _subtasksChanged = true;
        _changed();
      },
      decoration: InputDecoration(
        labelText: label,
        border: const OutlineInputBorder(),
      ),
    ),
  );
}

class _SubtaskEditor {
  _SubtaskEditor(Map source)
    : title = TextEditingController(
        text:
            source['title']?.toString() ?? source['summary']?.toString() ?? '',
      ),
      tag = TextEditingController(text: source['tag']?.toString() ?? ''),
      assignee = TextEditingController(
        text: source['assignee']?.toString() ?? '',
      );

  final TextEditingController title;
  final TextEditingController tag;
  final TextEditingController assignee;

  Map<String, String> snapshot() => {
    'title': title.text,
    'tag': tag.text,
    'assignee': assignee.text,
  };

  MeetingDraftSubtask toModel() => MeetingDraftSubtask(
    title: title.text,
    tag: tag.text.trim().isEmpty ? null : tag.text,
    assignee: assignee.text.trim().isEmpty ? null : assignee.text,
  );

  void dispose() {
    title.dispose();
    tag.dispose();
    assignee.dispose();
  }
}
