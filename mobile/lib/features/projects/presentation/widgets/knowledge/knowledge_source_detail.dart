import 'package:material_ui/material_ui.dart';
import 'package:syntrace/features/meetings/data/models/knowledge_source_model.dart';
import '../../../data/knowledge/project_knowledge_policy.dart';
import '../../../data/knowledge/manual_extraction_policy.dart';
import 'manual_extraction_editor.dart';
import '../../../data/knowledge/project_knowledge_repository.dart';
import '../../../data/models/project_api_model.dart';

class KnowledgeSourceDetail extends StatefulWidget {
  const KnowledgeSourceDetail({
    super.key,
    required this.repository,
    required this.details,
    required this.onBack,
    required this.onEdit,
    required this.onChanged,
    required this.onAccessLost,
  });
  final ProjectKnowledgeRepository repository;
  final KnowledgeSourceDetails details;
  final VoidCallback onBack;
  final VoidCallback onEdit;
  final VoidCallback onChanged;
  final ValueChanged<String> onAccessLost;
  @override
  State<KnowledgeSourceDetail> createState() => _KnowledgeSourceDetailState();
}

class _KnowledgeSourceDetailState extends State<KnowledgeSourceDetail> {
  final _decisions = <String, bool>{};
  bool _busy = false;
  bool _manual = false;
  bool _confirmWithdraw = false;
  bool _confirmReject = false;
  String? _error;
  List<ProjectApiModel>? _targets;
  ProjectApiModel? _target;

  Future<void> _loadTargets() async {
    if (_busy || !widget.repository.isCurrent) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final targets = await widget.repository.linkTargets(
        widget.details.source,
      );
      if (mounted && widget.repository.isCurrent) {
        setState(() {
          _targets = targets;
          _target = null;
        });
      }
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

  Future<void> _run(Future<void> Function() action) async {
    if (_busy || !widget.repository.isCurrent) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
      if (mounted && widget.repository.isCurrent) widget.onChanged();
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
  Widget build(BuildContext context) {
    final repository = widget.repository;
    final detail = widget.details;
    final source = detail.source;
    final allows = repository.access.allows;
    final edit = ProjectKnowledgePolicy.canEdit(
      source,
      allows,
      isCompanyAdmin: repository.access.isCompanyManager,
    );
    final review = ProjectKnowledgePolicy.canReview(
      source,
      allows,
      isCompanyAdmin: repository.access.isCompanyManager,
    );
    final withdraw = ProjectKnowledgePolicy.canWithdraw(
      source,
      allows,
      isCompanyAdmin: repository.access.isCompanyManager,
    );
    final manualAllowed = ManualExtractionPolicy.canSubmit(
      source,
      allows,
      isCompanyAdmin: repository.access.isCompanyManager,
    );
    if (_manual && manualAllowed && repository.isCurrent) {
      return ManualExtractionEditor(
        details: detail,
        busy: _busy,
        error: _error,
        onCancel: () => setState(() {
          _manual = false;
          _error = null;
        }),
        onSubmit: (items, transcript) => _run(
          () => repository.submitManual(detail, items, transcript: transcript),
        ),
      );
    }
    final allReviewed = _decisions.length == detail.evidence.length;
    final canPublish = allReviewed && _decisions.values.any((v) => v);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: _busy ? null : widget.onBack,
            icon: const Icon(Icons.arrow_back),
            label: const Text('Back to sources'),
          ),
        ),
        Text(source.title, style: Theme.of(context).textTheme.titleLarge),
        Text('Version ${source.version} · ${source.status.label}'),
        if (detail.fileName != null) Text('File: ${detail.fileName}'),
        if (detail.failureCode != null)
          Text('Extraction status: ${detail.failureCode}'),
        const SizedBox(height: 8),
        if (detail.sourceText?.isNotEmpty == true)
          ExpansionTile(
            tilePadding: EdgeInsets.zero,
            title: const Text('Source content'),
            children: [
              Align(
                alignment: Alignment.centerLeft,
                child: SelectableText(detail.sourceText!),
              ),
            ],
          ),
        if (detail.isProcessing)
          const Text(
            'Processing is in progress. Refresh the list to check the latest status.',
          ),
        if (detail.evidence.isEmpty && !detail.isProcessing)
          const Text('No evidence returned for this version.'),
        for (final item in detail.evidence)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${item.kind.label} · ${item.decision.name}',
                    style: Theme.of(context).textTheme.labelMedium,
                  ),
                  const SizedBox(height: 6),
                  SelectableText(item.text),
                  if (item.quote.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Text('Evidence: ${item.quote}'),
                    ),
                  if (review)
                    Wrap(
                      spacing: 8,
                      children: [
                        ChoiceChip(
                          label: const Text('Approve'),
                          selected: _decisions[item.id] == true,
                          onSelected: _busy
                              ? null
                              : (_) =>
                                    setState(() => _decisions[item.id] = true),
                        ),
                        ChoiceChip(
                          label: const Text('Reject'),
                          selected: _decisions[item.id] == false,
                          onSelected: _busy
                              ? null
                              : (_) =>
                                    setState(() => _decisions[item.id] = false),
                        ),
                      ],
                    ),
                ],
              ),
            ),
          ),
        const SizedBox(height: 8),
        if (review) ...[
          Text(
            'Reviewed ${_decisions.length} of ${detail.evidence.length} items',
          ),
          FilledButton(
            onPressed: !_busy && canPublish
                ? () => _run(
                    () => repository.review(detail, _decisions, publish: true),
                  )
                : null,
            child: const Text('Publish approved evidence'),
          ),
          if (!_confirmReject)
            OutlinedButton(
              onPressed: _busy
                  ? null
                  : () => setState(() => _confirmReject = true),
              child: const Text('Reject this version'),
            )
          else
            OutlinedButton(
              onPressed: _busy
                  ? null
                  : () => _run(
                      () => repository.review(detail, {
                        for (final item in detail.evidence) item.id: false,
                      }, publish: false),
                    ),
              child: const Text('Confirm rejection of this version'),
            ),
        ],
        if (ProjectKnowledgePolicy.canLink(
          source,
          allows,
          isCompanyAdmin: repository.access.isCompanyManager,
        )) ...[
          OutlinedButton(
            onPressed: _busy ? null : _loadTargets,
            child: const Text('Choose project to link'),
          ),
          if (_targets != null) ...[
            const Text(
              'Only projects belonging to this client are listed. Linking invalidates any previous publication and may require a new review.',
            ),
            if (_targets!.isEmpty)
              const Text('No accessible projects for this client.'),
            if (_targets!.isNotEmpty)
              DropdownButton<ProjectApiModel>(
                isExpanded: true,
                value: _target,
                hint: const Text('Select project'),
                items: [
                  for (final project in _targets!)
                    DropdownMenuItem(
                      value: project,
                      child: Text(
                        project.name,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
                onChanged: _busy
                    ? null
                    : (value) => setState(() => _target = value),
              ),
            FilledButton(
              onPressed: _busy || _target == null
                  ? null
                  : () => _run(() => repository.link(source, _target!)),
              child: const Text('Confirm link to project'),
            ),
          ],
        ],
        if (edit)
          OutlinedButton(
            onPressed: _busy ? null : widget.onEdit,
            child: const Text('Create new version'),
          ),
        if (manualAllowed)
          OutlinedButton(
            onPressed: _busy
                ? null
                : () => setState(() {
                    _manual = true;
                    _error = null;
                  }),
            child: const Text('Manual extraction'),
          ),
        if (edit && source.canRetry)
          OutlinedButton(
            onPressed: _busy
                ? null
                : () => _run(() => repository.retry(source)),
            child: const Text('Retry extraction'),
          ),
        if (withdraw) ...[
          if (_confirmWithdraw) ...[
            const Text(
              'Withdrawal removes this source from accessible knowledge, including its publication.',
            ),
            FilledButton(
              onPressed: _busy
                  ? null
                  : () => _run(() => repository.withdraw(source)),
              child: const Text('Confirm withdrawal'),
            ),
            TextButton(
              onPressed: _busy
                  ? null
                  : () => setState(() => _confirmWithdraw = false),
              child: const Text('Cancel withdrawal'),
            ),
          ] else
            TextButton(
              onPressed: _busy
                  ? null
                  : () => setState(() => _confirmWithdraw = true),
              child: const Text('Withdraw source'),
            ),
        ],
        if (_busy) const LinearProgressIndicator(),
        if (_error != null) Text(_error!),
      ],
    );
  }
}
