import 'package:syntrace/shared/widgets/layouts/app_page_scaffold.dart';
import 'jira_metadata_blocker_message.dart';
import 'jira_creation_correlation_notice.dart';
import 'jira_explicit_confirmation_dialog.dart';
import 'dart:async';
import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';
import 'package:syntrace/core/cache/cache_scope.dart';
import 'package:syntrace/core/cache/cache_session_guard.dart';
import 'package:syntrace/core/permissions/permission_runtime.dart';
import 'package:syntrace/core/services/current_user_service.dart';
import '../../data/jira_write/jira_confirmed_preview.dart';
import '../../data/jira_write/jira_metadata_request.dart';
import '../../data/jira_write/jira_metadata_review.dart';
import '../../data/jira_write/jira_persistent_preview.dart';
import '../../data/jira_write/jira_write_repository.dart';
import '../../data/jira_write/jira_write_request.dart';
import 'jira_preview_card.dart';

class JiraMetadataReviewScreen extends StatefulWidget {
  const JiraMetadataReviewScreen({
    super.key,
    required this.draft,
    required this.request,
  });
  final JiraPersistentPreview draft;
  final JiraWriteRequest request;
  @override
  State<JiraMetadataReviewScreen> createState() =>
      _JiraMetadataReviewScreenState();
}

class _JiraMetadataReviewScreenState extends State<JiraMetadataReviewScreen> {
  final _repo = JiraWriteRepository();
  late final _access = PermissionRuntime.instance.cubit.state;
  final _choices = <int, Map<String, dynamic>>{};
  CacheSessionGuard? _guard;
  StreamSubscription<dynamic>? _subscription;
  Timer? _timer;
  CancelToken? _token;
  JiraMetadataReview? _review;
  List<JiraActionMetadata> _options = [];
  JiraMetadataRequest? _reviewedRequest;
  JiraConfirmedPreview? _receipt;
  bool _busy = false;
  bool _blocked = false;
  bool _mustReload = false;
  bool _revoked = false;
  String? _error;

  bool get _allowed =>
      !_revoked &&
      _guard?.isValid == true &&
      identical(_access, PermissionRuntime.instance.cubit.state) &&
      JiraWritePolicy.canProposePlan(widget.request.actions, _access.allows);
  bool get _expired => widget.draft.isExpired;
  bool get _canEdit =>
      _allowed &&
      !_busy &&
      !_expired &&
      !_blocked &&
      !_mustReload &&
      _receipt == null;
  bool get _canConfirm =>
      _canEdit &&
      _reviewedRequest != null &&
      _review?.canConfirmAt(DateTime.now()) == true;

  @override
  void initState() {
    super.initState();
    final scope = CacheScope.fromCurrentUser();
    if (scope != null) {
      try {
        _guard = CacheSessionGuard.capture(scope);
      } catch (_) {}
    }
    _subscription = PermissionRuntime.instance.cubit.stream.listen(
      (_) => _checkAccess(),
    );
    CurrentUserService.instance.userNotifier.addListener(_checkAccess);
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      if (!_allowed) {
        _checkAccess();
        return;
      }
      if (_review != null &&
          (_expired ||
              (_review!.reviewExpiresAtUtc != null &&
                  !_review!.reviewExpiresAtUtc!.isAfter(
                    DateTime.now().toUtc(),
                  )))) {
        _review = null;
        _reviewedRequest = null;
      }
      if (_expired) {
        _options = [];
        _choices.clear();
      }
      setState(() {});
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_resolve());
    });
  }

  void _clearReview() {
    _review = null;
    _reviewedRequest = null;
  }

  void _checkAccess() {
    if (!mounted || _allowed || _revoked) return;
    _token?.cancel();
    setState(() {
      _revoked = true;
      _busy = false;
      _clearReview();
      _choices.clear();
      _options = [];
      _receipt = null;
      _error = null;
    });
  }

  JiraMetadataRequest _request() => JiraMetadataRequest(
    expectedRevision: widget.draft.revision,
    choices: _choices.entries
        .map(
          (e) => JiraMetadataChoice(
            actionIndex: e.key,
            issueTypeId: e.value['issueTypeId'] as String?,
            subtaskTypeId: e.value['subtaskTypeId'] as String?,
            assigneeAccountId: e.value['assigneeAccountId'] as String?,
            transitionId: e.value['transitionId'] as String?,
            assigneeSearch: e.value['assigneeSearch'] as String?,
            assigneeStartAt: e.value['assigneeStartAt'] as int? ?? 0,
          ),
        )
        .toList(),
  );

  void _change(int index, String key, Object? value) {
    if (!_canEdit) return;
    setState(() {
      final choice = _choices.putIfAbsent(index, () => {});
      if (value == null) {
        choice.remove(key);
      } else {
        choice[key] = value;
      }
      if (key == 'issueTypeId') choice.remove('subtaskTypeId');
      if (key == 'assigneeSearch' || key == 'assigneeStartAt') {
        choice.remove('assigneeAccountId');
        if (key == 'assigneeSearch') choice.remove('assigneeStartAt');
      }
      _clearReview();
      _error = null;
    });
  }

  bool _valid(CancelToken token) =>
      mounted && _allowed && identical(token, _token) && !token.isCancelled;
  void _failure(Object error, {required bool confirming}) {
    final status = error is JiraWriteFailure ? error.status : 0;
    setState(() {
      _clearReview();
      _options = [];
      if (const {401, 403, 404}.contains(status)) {
        _blocked = true;
        _choices.clear();
        _receipt = null;
        _error = 'Access unavailable. Return to the draft to verify access.';
      } else {
        _mustReload = confirming || status == 409;
        _error = confirming
            ? 'Confirmation outcome is unverified. Return to the draft to reload its latest state. Do not repeat confirmation.'
            : error is JiraWriteFailure
            ? error.message
            : 'Unable to verify Jira metadata.';
      }
    });
  }

  Future<void> _resolve() async {
    if (!_canEdit) return;
    final token = CancelToken();
    _token?.cancel();
    _token = token;
    setState(() {
      _busy = true;
      _clearReview();
      _error = null;
    });
    try {
      final request = _request();
      final result = await _repo.resolveMetadata(
        previewId: widget.draft.id,
        metadata: request,
        request: widget.request,
        token: token,
      );
      if (!_valid(token) || _expired) return;
      final review = JiraMetadataReview.fromJson(
        result,
        expectedPreviewId: widget.draft.id,
        expectedProjectId: widget.draft.projectId,
        expectedRevision: widget.draft.revision,
        expectedActions: widget.draft.data['actions'] as List,
      );
      // Validate option lists before publishing any metadata.
      for (final action in review.actions) {
        for (final key in [
          'issueTypes',
          'subtaskTypes',
          'assignees',
          'transitions',
        ]) {
          action.options(key);
        }
      }
      if (review.reviewExpiresAtUtc?.isAfter(widget.draft.expiresAtUtc) ==
          true) {
        throw const FormatException('Unexpected review lifetime.');
      }
      setState(() {
        _review = review;
        _options = review.actions;
        _reviewedRequest = request;
      });
    } catch (e) {
      if (_valid(token)) _failure(e, confirming: false);
    } finally {
      if (_valid(token)) setState(() => _busy = false);
    }
  }

  Future<void> _confirm() async {
    if (!_canConfirm) return;
    final review = _review!;
    final reviewedRequest = _reviewedRequest!;
    String? explicitText;
    bool? accepted;

    if (review.requiresElevatedConfirmation) {
      explicitText = await showDialog<String>(
        context: context,
        barrierDismissible: false,
        builder: (_) => JiraExplicitConfirmationDialog(
          review: review,
          isAllowed: () =>
              mounted &&
              _canConfirm &&
              identical(review, _review) &&
              identical(reviewedRequest, _reviewedRequest),
        ),
      );

      accepted =
          explicitText != null &&
          explicitText == review.explicitConfirmationText;
    } else {
      accepted = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Save explicit confirmation?'),
          content: const Text(
            'Confirm the exact reviewed proposal and Jira selections. This saves a confirmation only; it does not execute Jira changes.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Save confirmation'),
            ),
          ],
        ),
      );
    }
    if (!mounted ||
        accepted != true ||
        !_canConfirm ||
        !identical(review, _review) ||
        !identical(reviewedRequest, _reviewedRequest)) {
      return;
    }
    final token = CancelToken();
    _token?.cancel();
    _token = token;
    setState(() {
      _busy = true;
      _clearReview();
      _error = null;
    });
    try {
      final result = await _repo.confirmPreview(
        previewId: widget.draft.id,
        confirmation: JiraConfirmationRequest(
          metadata: reviewedRequest,
          reviewToken: review.reviewToken!,
          confirmed: true,
          explicitConfirmationText: explicitText,
        ),
        request: widget.request,
        token: token,
      );
      if (!_valid(token)) return;
      final receipt = JiraConfirmedPreview.fromJson(
        result,
        expectedPreviewId: widget.draft.id,
        expectedProjectId: widget.draft.projectId,
        expectedRevision: widget.draft.revision,
      );
      if (receipt.expiresAtUtc != widget.draft.expiresAtUtc) {
        throw const FormatException('Unexpected receipt expiration.');
      }
      setState(() {
        _receipt = receipt;
        _options = [];
        _choices.clear();
      });
    } catch (e) {
      if (_valid(token)) _failure(e, confirming: true);
    } finally {
      if (_valid(token)) setState(() => _busy = false);
    }
  }

  Future<void> _search(JiraActionMetadata action) async {
    var text = action.assigneeSearch ?? '';
    final result = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Search assignable users'),
        content: TextFormField(
          initialValue: text,
          maxLength: 255,
          onChanged: (value) => text = value,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, text.trim()),
            child: const Text('Search'),
          ),
        ],
      ),
    );
    if (!mounted || !_canEdit || result == null || result.isEmpty) return;
    _change(action.index, 'assigneeSearch', result);
    await _resolve();
  }

  Widget _picker(
    JiraActionMetadata action,
    String listKey,
    String field,
    String label,
  ) {
    final options = action.options(listKey);
    if (options.isEmpty) return Text('$label: no options returned');
    final selected = _choices[action.index]?[field] ?? action.selected(field);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: DropdownButtonFormField<String>(
        key: ValueKey(
          '${action.index}-$field-$selected-${options.map((o) => o.id).join(',')}',
        ),
        initialValue: options.any((o) => o.id == selected)
            ? selected as String
            : null,
        isExpanded: true,
        decoration: InputDecoration(labelText: label),
        items: [
          for (final option in options)
            DropdownMenuItem(
              value: option.id,
              child: Text(
                '${option.name}${option.destination == null ? '' : ' → ${option.destination}'} · ${option.id}',
                overflow: TextOverflow.ellipsis,
              ),
            ),
        ],
        onChanged: _canEdit
            ? (value) => _change(action.index, field, value)
            : null,
      ),
    );
  }

  Widget _actionCard(JiraActionMetadata action) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '${action.index + 1}. ${action.operation.toUpperCase()} ${action.issueKey ?? ''}',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            if (action.targetSummary != null)
              SelectableText(action.targetSummary!),
            if (action.targetUpdatedAt != null)
              Text('Target updated: ${action.targetUpdatedAt!.toLocal()}'),
            if (action.operation == 'create') ...[
              _picker(action, 'issueTypes', 'issueTypeId', 'Issue type'),
              if (action.options('subtaskTypes').isNotEmpty ||
                  action.blockers.any(
                    (b) => b['code'] == 'subtaskTypeSelectionRequired',
                  ))
                _picker(
                  action,
                  'subtaskTypes',
                  'subtaskTypeId',
                  'Subtask type',
                ),
            ],
            if (action.operation == 'assign') ...[
              _picker(
                action,
                'assignees',
                'assigneeAccountId',
                'Assignable Jira account',
              ),
              Wrap(
                spacing: 8,
                children: [
                  TextButton(
                    onPressed: _canEdit ? () => _search(action) : null,
                    child: const Text('Search users'),
                  ),
                  if (action.nextAssigneeStartAt != null)
                    TextButton(
                      onPressed: _canEdit
                          ? () {
                              if (action.assigneeSearch != null) {
                                _change(
                                  action.index,
                                  'assigneeSearch',
                                  action.assigneeSearch,
                                );
                              }
                              _change(
                                action.index,
                                'assigneeStartAt',
                                action.nextAssigneeStartAt,
                              );
                              unawaited(_resolve());
                            }
                          : null,
                      child: const Text('Next search window'),
                    ),
                ],
              ),
              if (action.data['assigneeSearchLimited'] == true)
                const Text(
                  'Results are a bounded Jira search window; select an account explicitly.',
                ),
            ],
            if (action.operation == 'transition')
              _picker(action, 'transitions', 'transitionId', 'Transition'),
            for (final group in ['fields', 'subtaskFields'])
              if (action.data[group] is List &&
                  (action.data[group] as List).isNotEmpty)
                ExpansionTile(
                  title: Text(
                    group == 'fields' ? 'Jira fields' : 'Subtask fields',
                  ),
                  children: [
                    for (final field
                        in (action.data[group] as List).whereType<Map>())
                      ListTile(
                        dense: true,
                        title: Text('${field['name']}'),
                        subtitle: Text(
                          '${field['required'] == true ? 'Required' : 'Optional'} · ${field['canSet'] == true ? 'Settable' : 'Not settable'} · ${field['hasDefaultValue'] == true ? 'Has default' : 'No default'}',
                        ),
                      ),
                  ],
                ),
            for (final blocker in action.blockers)
              ListTile(
                dense: true,
                leading: Icon(
                  Icons.warning_amber,
                  color: Theme.of(context).colorScheme.error,
                ),
                title: Text(jiraMetadataBlockerMessage(blocker)),
                subtitle: Text(
                  [
                    blocker['field'],
                    blocker['detail'],
                  ].whereType<String>().join(' · '),
                ),
              ),
            if (action.blockers.isEmpty)
              const Text('No blockers in last metadata observation.'),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_busy,
    child: WorkspaceDetailScaffold(
      appBar: AppBar(title: const Text('Review Jira metadata')),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 850),
            child: ListView(
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              padding: EdgeInsets.all(MediaQuery.sizeOf(context).width < 390 ? 12 : 16),
              children: [
                if (!_allowed || _blocked)
                  const Text('Jira review access unavailable.')
                else if (_receipt != null) ...[
                  WorkspaceBanner(
                    mark: const Icon(Icons.verified_outlined),
                    title: 'Confirmation saved · Revision ${_receipt!.revision}',
                    description: 'Not executed. No Jira changes have been made.',
                  ),
                ] else ...[
                  WorkspaceBanner(
                    mark: const Icon(Icons.fact_check_outlined),
                    title: 'Review revision ${widget.draft.revision}',
                    description: 'Live Jira metadata is an observation, not an execution grant.',
                  ),
                  const SizedBox(height: 12),
                  if (!_mustReload && !_expired)
                    JiraPreviewCard(preview: widget.draft.data),
                  if (_expired)
                    const Text('Draft expired. Return to start a new preview.'),
                  if (_busy) const LinearProgressIndicator(),
                  if (_error != null)
                    Padding(
                      padding: const EdgeInsets.all(12),
                      child: Text(
                        _error!,
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.error,
                        ),
                      ),
                    ),
                  if (!_mustReload && !_expired) ...[
                    if (_review?.creationCorrelationMarkerAdded == true)
                      const JiraCreationCorrelationNotice(),
                    for (final action in _options) _actionCard(action),
                    if (_review == null && _options.isNotEmpty)
                      const Text(
                        'Selections changed or review expired. Check live metadata again.',
                      ),
                    if (_review?.requiresElevatedConfirmation == true)
                      const Text(
                        'Bulk or destructive operations require a separate typed confirmation.',
                      ),
                    if (_review?.reviewExpiresAtUtc != null)
                      Text(
                        'Review valid until ${_review!.reviewExpiresAtUtc!.toLocal()}',
                      ),
                    OutlinedButton.icon(
                      onPressed: _canEdit ? _resolve : null,
                      icon: const Icon(Icons.refresh),
                      label: const Text('Check live metadata'),
                    ),
                    FilledButton.icon(
                      onPressed: _canConfirm ? _confirm : null,
                      icon: const Icon(Icons.fact_check_outlined),
                      label: const Text('Confirm reviewed draft'),
                    ),
                  ],
                ],
                TextButton(
                  onPressed: _busy ? null : () => Navigator.pop(context),
                  child: const Text('Return to draft / reload'),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );

  @override
  void dispose() {
    _token?.cancel();
    _timer?.cancel();
    _subscription?.cancel();
    CurrentUserService.instance.userNotifier.removeListener(_checkAccess);
    _clearReview();
    _choices.clear();
    _options = [];
    _receipt = null;
    super.dispose();
  }
}
