import 'jira_execution_management_panel.dart';
import '../../data/jira_write/jira_confirmed_preview.dart';
import 'jira_metadata_review_screen.dart';
import 'dart:async';

import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';
import 'package:syntrace/core/cache/cache_scope.dart';
import 'package:syntrace/core/cache/cache_session_guard.dart';
import 'package:syntrace/core/permissions/permission_runtime.dart';
import 'package:syntrace/core/services/current_user_service.dart';

import '../../data/jira_write/jira_persistent_preview.dart';
import '../../data/jira_write/jira_write_repository.dart';
import '../../data/jira_write/jira_write_request.dart';
import 'jira_preview_card.dart';

enum _PreviewOperation { reload, revise, discard }

class JiraPersistentPreviewPanel extends StatefulWidget {
  const JiraPersistentPreviewPanel({
    super.key,
    required this.initialPreview,
    required this.request,
    required this.onClosed,
  });

  final JiraPersistentPreview initialPreview;
  final JiraWriteRequest request;
  final VoidCallback onClosed;

  @override
  State<JiraPersistentPreviewPanel> createState() =>
      _JiraPersistentPreviewPanelState();
}

class _JiraPersistentPreviewPanelState
    extends State<JiraPersistentPreviewPanel> {
  final _repository = JiraWriteRepository();
  final _instruction = TextEditingController();

  late JiraPersistentPreview _draft;
  JiraConfirmedPreview? _confirmed;

  Future<void> _openMetadata() async {
    if (!_allowed ||
        _busy ||
        _requiresReload ||
        _draft.isExpired ||
        _confirmed != null) {
      return;
    }
    setState(() => _busy = true);
    try {
      await Navigator.of(context).push<void>(
        MaterialPageRoute<void>(
          builder: (_) =>
              JiraMetadataReviewScreen(draft: _draft, request: widget.request),
        ),
      );
    } finally {
      if (mounted && _allowed) {
        setState(() {
          _busy = false;
          _requiresReload = true;
          _editing = false;
          _question = null;
        });
        await _perform(_PreviewOperation.reload);
      }
    }
  }

  late final _access = PermissionRuntime.instance.cubit.state;

  CacheSessionGuard? _guard;
  StreamSubscription<dynamic>? _permissions;
  Timer? _timer;
  CancelToken? _token;

  bool _busy = false;
  bool _revoked = false;
  bool _requiresReload = false;
  bool _editing = false;

  String? _question;
  String? _error;

  bool get _allowed =>
      !_revoked &&
      _guard?.isValid == true &&
      identical(_access, PermissionRuntime.instance.cubit.state) &&
      JiraWritePolicy.canProposePlan(widget.request.actions, _access.allows);

  @override
  void initState() {
    super.initState();

    _draft = widget.initialPreview;

    final scope = CacheScope.fromCurrentUser();

    if (scope != null) {
      try {
        _guard = CacheSessionGuard.capture(scope);
      } catch (_) {}
    }

    _permissions = PermissionRuntime.instance.cubit.stream.listen(
      (_) => _checkAccess(),
    );

    CurrentUserService.instance.userNotifier.addListener(_checkAccess);

    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;

      if (!_allowed) {
        _checkAccess();
        return;
      }

      if (!_busy && _draft.isExpired) {
        _instruction.clear();
        _editing = false;
        _question = null;
      }

      setState(() {});
    });
  }

  void _checkAccess() {
    if (!mounted || _allowed || _revoked) return;

    _token?.cancel();
    _timer?.cancel();
    _instruction.clear();

    setState(() {
      _revoked = true;
      _busy = false;
      _editing = false;
      _question = null;
      _error = null;
    });

    widget.onClosed();
  }

  String get _remaining {
    final duration = _draft.remainingAt(DateTime.now());

    final minutes = duration.inMinutes;
    final seconds = duration.inSeconds.remainder(60);

    return '${minutes.toString().padLeft(2, '0')}:'
        '${seconds.toString().padLeft(2, '0')}';
  }

  Future<void> _perform(_PreviewOperation operation) async {
    if (!_allowed || _busy) return;

    if (operation != _PreviewOperation.reload &&
        (_draft.isExpired || _requiresReload)) {
      return;
    }

    final instruction = _instruction.text.trim();

    if (operation == _PreviewOperation.revise &&
        (!_draft.canRevise ||
            instruction.isEmpty ||
            instruction.length > 2000)) {
      return;
    }

    final token = CancelToken();
    _token?.cancel();
    _token = token;

    bool valid() =>
        mounted && _allowed && identical(_token, token) && !token.isCancelled;

    setState(() {
      _busy = true;
      _error = null;
      _question = null;
    });

    try {
      if (operation == _PreviewOperation.discard) {
        await _repository.discardPreview(
          previewId: _draft.id,
          expectedRevision: _draft.revision,
          request: widget.request,
          token: token,
        );

        if (!valid()) return;

        widget.onClosed();
        return;
      }

      final response = operation == _PreviewOperation.reload
          ? await _repository.reloadPreview(
              previewId: _draft.id,
              request: widget.request,
              token: token,
            )
          : await _repository.revisePreview(
              previewId: _draft.id,
              expectedRevision: _draft.revision,
              instruction: instruction,
              request: widget.request,
              token: token,
            );

      if (!valid()) return;

      if (response['status'] == 'confirmed') {
        if (operation != _PreviewOperation.reload) {
          throw const FormatException('Unexpected confirmation response.');
        }
        final receipt = JiraConfirmedPreview.fromJson(
          response,
          expectedPreviewId: _draft.id,
          expectedProjectId: _draft.projectId,
        );
        if (receipt.reviewedRevision < _draft.revision ||
            receipt.expiresAtUtc != _draft.expiresAtUtc) {
          throw const FormatException('Unexpected confirmation revision.');
        }
        _instruction.clear();
        setState(() {
          _confirmed = receipt;
          _requiresReload = false;
          _editing = false;
          _question = null;
        });
        return;
      }
      if (response['status'] == 'clarification') {
        final question = response['question'];

        if (operation != _PreviewOperation.revise ||
            response['previewId'] != _draft.id ||
            response['revision'] != _draft.revision ||
            response['persisted'] != true ||
            question is! String ||
            question.trim().isEmpty) {
          throw const FormatException('Unexpected clarification response.');
        }

        setState(() {
          _question = question;
          _editing = true;
        });

        return;
      }

      final next = operation == _PreviewOperation.revise
          ? _draft.acceptRevision(response)
          : JiraPersistentPreview.fromJson(response);

      if (next.id != _draft.id ||
          next.projectId != _draft.projectId ||
          next.revision < _draft.revision ||
          next.expiresAtUtc != _draft.expiresAtUtc) {
        throw const FormatException('Unexpected preview identity or revision.');
      }

      _instruction.clear();

      setState(() {
        _draft = next;
        _requiresReload = false;
        _editing = false;
      });
    } catch (error) {
      if (!valid()) return;

      if (error is JiraWriteFailure &&
          const {401, 403, 404}.contains(error.status)) {
        _instruction.clear();

        setState(() {
          _revoked = true;
          _question = null;
        });

        widget.onClosed();
        return;
      }

      setState(() {
        // Conflicts and ambiguous mutation outcomes require reloading.
        // Do not continue displaying an unverified revision.
        _requiresReload = true;

        _error = error is JiraWriteFailure
            ? error.message
            : 'Preview could not be verified. Reload before continuing.';

        _editing = false;
      });
    } finally {
      if (valid()) {
        setState(() => _busy = false);
      }
    }
  }

  Future<void> _confirmDiscard() async {
    if (!_allowed || _busy || _requiresReload || !_draft.canDiscard) {
      return;
    }

    final accepted = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Discard preview?'),
        content: const Text(
          'Discard this saved draft? No Jira issues will be modified.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Keep draft'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Discard'),
          ),
        ],
      ),
    );

    if (!mounted || accepted != true) return;

    await _perform(_PreviewOperation.discard);
  }

  @override
  Widget build(BuildContext context) {
    if (!_allowed) return const SizedBox.shrink();
    if (_confirmed != null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Icon(Icons.verified_outlined, size: 32),
                  const SizedBox(height: 12),
                  Text(
                    'Confirmation saved',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                  Text('Revision ${_confirmed!.revision}'),
                  Text('Reviewed revision ${_confirmed!.reviewedRevision}'),
                  const Text(
                    'Confirmation alone does not execute Jira changes.',
                  ),
                ],
              ),
            ),
          ),
          JiraExecutionManagementPanel(
            key: ValueKey('${_draft.id}-${_confirmed!.revision}'),
            previewId: _draft.id,
            receipt: _confirmed!,
            request: widget.request,
          ),
          const SizedBox(height: 12),
          OutlinedButton(
            onPressed: widget.onClosed,
            child: const Text('Close receipt'),
          ),
        ],
      );
    }

    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final expired = _draft.isExpired;
    final canEdit = !_busy && !_requiresReload && _draft.canRevise;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Card(
          elevation: 0,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(Icons.history, color: colors.primary),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        'Persistent Jira preview',
                        style: theme.textTheme.titleMedium,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Text('Revision ${_draft.revision}/20'),
                Text(
                  expired ? 'Preview expired' : 'Expires in $_remaining',
                  style: theme.textTheme.titleMedium?.copyWith(
                    color: expired ? colors.error : colors.primary,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  'Expires at: '
                  '${MaterialLocalizations.of(context).formatFullDate(_draft.expiresAtUtc.toLocal())} '
                  '${MaterialLocalizations.of(context).formatTimeOfDay(TimeOfDay.fromDateTime(_draft.expiresAtUtc.toLocal()))}',
                ),
                const SizedBox(height: 10),
                LinearProgressIndicator(
                  value: (_draft.remainingAt(DateTime.now()).inSeconds / 1800)
                      .clamp(0.0, 1.0)
                      .toDouble(),
                ),
                const SizedBox(height: 8),
                Text(
                  'Preview ID: ${_draft.id}',
                  style: theme.textTheme.bodySmall,
                ),
              ],
            ),
          ),
        ),
        if (_busy) const LinearProgressIndicator(),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.all(12),
            child: Text(_error!, style: TextStyle(color: colors.error)),
          ),
        if (!_requiresReload && !expired) JiraPreviewCard(preview: _draft.data),
        if (!_requiresReload && !expired)
          FilledButton.icon(
            onPressed: _busy ? null : _openMetadata,
            icon: const Icon(Icons.fact_check_outlined),
            label: const Text('Review live Jira metadata'),
          ),
        if (_question != null && !_requiresReload && !expired)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Jarvis needs clarification',
                    style: theme.textTheme.titleMedium,
                  ),
                  const SizedBox(height: 8),
                  SelectableText(_question!),
                  const SizedBox(height: 8),
                  const Text('The current saved revision is unchanged.'),
                ],
              ),
            ),
          ),
        if (_requiresReload)
          const Padding(
            padding: EdgeInsets.all(12),
            child: Text(
              'The current revision must be verified before editing.',
            ),
          ),
        if (_editing && !expired && !_requiresReload) ...[
          const SizedBox(height: 12),
          TextField(
            controller: _instruction,
            enabled: canEdit,
            minLines: 3,
            maxLines: 6,
            maxLength: 2000,
            decoration: const InputDecoration(
              labelText: 'Revision instructions',
              hintText: 'Describe how Jarvis should revise the draft...',
            ),
          ),
          FilledButton.icon(
            onPressed: canEdit
                ? () => _perform(_PreviewOperation.revise)
                : null,
            icon: const Icon(Icons.auto_awesome),
            label: const Text('Generate revised preview'),
          ),
          TextButton(
            onPressed: _busy
                ? null
                : () {
                    _instruction.clear();
                    setState(() => _editing = false);
                  },
            child: const Text('Cancel editing'),
          ),
        ] else if (!expired)
          OutlinedButton.icon(
            onPressed: canEdit ? () => setState(() => _editing = true) : null,
            icon: const Icon(Icons.edit_outlined),
            label: const Text('Revise with Jarvis'),
          ),
        if (_draft.revision >= 20 && !expired)
          const Text('Maximum revision limit reached.'),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            OutlinedButton.icon(
              onPressed: _busy || (expired && !_requiresReload)
                  ? null
                  : () => _perform(_PreviewOperation.reload),
              icon: const Icon(Icons.refresh),
              label: const Text('Reload preview'),
            ),
            OutlinedButton.icon(
              onPressed:
                  _busy || (expired && !_requiresReload) || _requiresReload
                  ? null
                  : _confirmDiscard,
              icon: Icon(Icons.delete_outline, color: colors.error),
              label: const Text('Discard preview'),
            ),
            if (expired || _requiresReload)
              TextButton.icon(
                onPressed: _busy ? null : widget.onClosed,
                icon: const Icon(Icons.add),
                label: const Text('Start new preview'),
              ),
          ],
        ),
        const SizedBox(height: 12),
        const Text('Execution is disabled. No Jira changes have been made.'),
      ],
    );
  }

  @override
  void dispose() {
    _timer?.cancel();
    _token?.cancel();
    _permissions?.cancel();

    CurrentUserService.instance.userNotifier.removeListener(_checkAccess);

    _instruction.dispose();

    super.dispose();
  }
}
