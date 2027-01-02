import 'package:syntrace/shared/widgets/layouts/app_page_scaffold.dart';
import 'package:syntrace/core/permissions/permission_runtime.dart';
import 'dart:async';

import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';
import 'package:syntrace/core/cache/cache_scope.dart';
import 'package:syntrace/core/cache/cache_session_guard.dart';
import 'package:syntrace/core/services/current_user_service.dart';

import '../../data/models/meeting_publication_models.dart';
import '../../data/repositories/meeting_publication_repository.dart';
import '../widgets/details/meeting_publication_ledger_card.dart';

class MeetingPublicationScreen extends StatefulWidget {
  const MeetingPublicationScreen({
    super.key,
    required this.meetingId,
    required this.draftId,
    required this.meetingProjectKey,
    required this.revision,
    required this.canPrepare,
    required this.isAllowed,
    required this.onMeetingReloaded,
    this.repository,
  });
  final String meetingId, draftId, meetingProjectKey;
  final int? revision;
  final bool canPrepare;
  final bool Function() isAllowed;
  final ValueChanged<Map<String, dynamic>> onMeetingReloaded;
  final MeetingPublicationRepository? repository;

  @override
  State<MeetingPublicationScreen> createState() =>
      _MeetingPublicationScreenState();
}

class _MeetingPublicationScreenState extends State<MeetingPublicationScreen> {
  late final _api = widget.repository ?? MeetingPublicationRepository();
  CacheSessionGuard? _guard;
  StreamSubscription<dynamic>? _permissionSubscription;
  String? _requestId;
  CancelToken? _token;
  MeetingPublicationPreparation? _prepared;
  MeetingPublicationStatus? _ledger;
  String? _parentId, _subtaskId, _message;
  final _choices = <int, MeetingPublicationChoice>{};
  final _searchText = <int, String>{};
  bool _busy = false,
      _checked = false,
      _dirty = true,
      _reloadRequired = false,
      _revoked = false,
      _hadLedger = false;

  bool get _allowed =>
      mounted && !_revoked && _guard?.isValid == true && widget.isAllowed();
  bool get _canPrepare =>
      _allowed &&
      !_busy &&
      _checked &&
      !_reloadRequired &&
      !_hadLedger &&
      _ledger == null &&
      widget.canPrepare &&
      _requestId != null;
  bool get _canStage => _canPrepare && !_dirty && _prepared?.ready == true &&
      _api.canStagePlan(_prepared!);

  @override
  void initState() {
    super.initState();
    final scope = CacheScope.fromCurrentUser();
    if (scope != null) {
      try {
        _guard = CacheSessionGuard.capture(scope);
        if (widget.revision != null) {
          _requestId = meetingPublicationRequestId(
            tenantId: scope.tenantId,
            userId: scope.userId,
            meetingId: widget.meetingId,
            draftId: widget.draftId,
            revision: widget.revision!,
          );
        }
      } catch (_) {
        _guard = null;
      }
    }
    CurrentUserService.instance.userNotifier.addListener(_checkAccess);
    _permissionSubscription = PermissionRuntime.instance.cubit.stream.listen((
      _,
    ) {
      _checkAccess();
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_refresh());
    });
  }

  void _checkAccess() {
    if (!mounted || _revoked || _allowed) return;
    _token?.cancel();
    setState(() {
      _revoked = true;
      _prepared = null;
      _ledger = null;
      _choices.clear();
      _searchText.clear();
      _message = null;
    });
  }

  bool _valid(CancelToken token) =>
      _allowed && identical(token, _token) && !token.isCancelled;
  @override
  void dispose() {
    _permissionSubscription?.cancel();
    _token?.cancel();
    CurrentUserService.instance.userNotifier.removeListener(_checkAccess);
    super.dispose();
  }

  int? _status(Object e) => e is DioException ? e.response?.statusCode : null;
  Future<void> _run(Future<void> Function(CancelToken) action) async {
    if (!_allowed || _busy) return;
    final token = CancelToken();
    _token?.cancel();
    _token = token;
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      await action(token);
    } catch (e) {
      if (!_valid(token)) return;
      if ({401, 403}.contains(_status(e))) {
        setState(() {
          _revoked = true;
          _prepared = null;
          _ledger = null;
          _choices.clear();
          _searchText.clear();
        });
      } else {
        setState(
          () => _message =
              'Unable to verify the server response. Refresh publication status before continuing.',
        );
      }
    } finally {
      if (mounted && identical(token, _token)) setState(() => _busy = false);
    }
  }

  void _acceptLedger(MeetingPublicationStatus ledger) {
    _ledger = ledger;
    _hadLedger = true;
    _checked = true;
    _prepared = null;
    _dirty = true;
    _choices.clear();
    _searchText.clear();
  }

  Future<void> _refresh() => _run((token) async {
    setState(() {
      _checked = false;
      _prepared = null;
      _dirty = true;
      _ledger = null;
    });
    final status = await _api.read(widget.meetingId, widget.draftId, token);
    if (!_valid(token)) return;
    setState(() {
      if (status != null) {
        _acceptLedger(status);
      } else if (_hadLedger || _reloadRequired) {
        _reloadRequired = true;
        _message =
            'No ledger could be verified. Reload the meeting before preparing again. Do not start a new attempt.';
      } else {
        _checked = true;
      }
    });
  });

  // Conflicts and ambiguous mutations are resolved with reads only.
  Future<void> _afterUncertain(
    CancelToken token, {
    required bool reloadMeeting,
  }) async {
    if (!_valid(token)) return;
    setState(() {
      _checked = false;
      _prepared = null;
      _dirty = true;
      _ledger = null;
      _reloadRequired = true;
    });
    try {
      final status = await _api.read(widget.meetingId, widget.draftId, token);
      if (!_valid(token)) return;
      if (status != null) setState(() => _acceptLedger(status));
      if (reloadMeeting || status == null) {
        final latest = await _api.reloadMeeting(
          widget.meetingId,
          widget.meetingProjectKey,
          token,
        );
        if (!_valid(token)) return;
        widget.onMeetingReloaded(latest);
      }
      if (!_valid(token)) return;
      setState(
        () => _message = status == null
            ? 'The meeting was reloaded. Close this screen and prepare from the latest draft. No request was replayed.'
            : 'The existing ledger was loaded. Review its recorded outcomes. No request was replayed.',
      );
    } catch (e) {
      if (!_valid(token)) return;
      if ({401, 403}.contains(_status(e))) rethrow;
      setState(
        () => _message =
            'The outcome could not be verified. Refresh status or reopen the meeting. Do not start a new publication.',
      );
    }
  }

  Future<void> _prepare() async {
    if (!_canPrepare) return;
    MeetingPublicationRequest request;
    try {
      request = MeetingPublicationRequest(
        expectedRevision: widget.revision!,
        requestId: _requestId!,
        parentIssueTypeId: _parentId,
        subtaskIssueTypeId: _subtaskId,
        choices: _choices.values.toList(),
      );
    } on FormatException catch (e) {
      setState(() => _message = e.message);
      return;
    }
    await _run((token) async {
      setState(() => _dirty = true);
      try {
        final prepared = await _api.prepare(
          widget.meetingId,
          widget.draftId,
          request,
          token,
        );
        if (!_valid(token)) return;
        setState(() {
          _prepared = prepared;
          _parentId = prepared.parentId;
          _subtaskId = prepared.subtaskId;
          _dirty = false;
        });
      } catch (e) {
        if (_status(e) == 409) {
          await _afterUncertain(token, reloadMeeting: true);
          return;
        }
        rethrow;
      }
    });
  }

  Future<bool> _confirm(String title, String message) async {
    if (!_allowed || _busy) return false;
    final accepted = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Confirm'),
          ),
        ],
      ),
    );
    return _allowed && accepted == true;
  }

  Future<void> _stage() async {
    if (!_canStage) return;
    final prepared = _prepared!;
    if (!await _confirm(
      'Save publication plan?',
      'Save the reviewed parent and subtask plan in the server ledger. No Jira issue will be created.',
    )) {
      return;
    }
    if (!_canStage || !identical(prepared, _prepared)) return;
    await _run((token) async {
      try {
        final status = await _api.stage(prepared, token);
        if (!_valid(token)) return;
        setState(() => _acceptLedger(status));
      } catch (e) {
        if ({401, 403}.contains(_status(e))) rethrow;
        await _afterUncertain(token, reloadMeeting: _status(e) == 409);
      }
    });
  }

  Future<void> _execute(int index) async {
    final ledger = _ledger;
    if (ledger == null ||
        !_api.canSendPlan(ledger) ||
        ledger.revision != widget.revision ||
        !ledger.canExecute(index) ||
        !_checked ||
        _busy ||
        !_allowed) {
      return;
    }
    final target = index == 0 ? 'parent issue' : 'subtask $index';
    if (!await _confirm(
      'Create Jira $target?',
      'Send only this $target for approved revision ${ledger.revision}. '
      'Jira may notify project members.',
    )) {
      return;
    }
    if (!_allowed || _busy || !_checked || !identical(ledger, _ledger)) return;
    await _run((token) async {
      try {
        final status = await _api.execute(
          ledger,
          index,
          token,
          explicitlyConfirmed: true,
        );
        if (_valid(token)) setState(() => _acceptLedger(status));
      } catch (e) {
        if ({401, 403}.contains(_status(e))) rethrow;
        await _afterUncertain(token, reloadMeeting: _status(e) == 409);
      }
    });
  }

  Future<void> _recover(int index, bool rearm) async {
    final ledger = _ledger;
    if (ledger == null ||
        !ledger.canRecover(index, rearm: rearm) ||
        !_checked ||
        _busy) {
      return;
    }
    if (!await _confirm(
      rearm ? 'Rearm unsent step?' : 'Review earlier attempt?',
      rearm
          ? 'Prepare the definitely unsent step again. This will not execute it.'
          : 'Ask the server to inspect the recorded attempt. No Jira issue will be created.',
    )) {
      return;
    }
    if (!_allowed || _busy || !_checked || !identical(ledger, _ledger)) return;
    await _run((token) async {
      try {
        final result = await _api.recover(
          ledger,
          index,
          token,
          explicitlyConfirmed: true,
          rearmNotSent: rearm,
        );
        if (!_valid(token)) return;
        setState(() {
          _acceptLedger(result.publication);
          _message = publicationRecoveryMessage(result.observation);
        });
      } catch (e) {
        if ({401, 403}.contains(_status(e))) rethrow;
        await _afterUncertain(token, reloadMeeting: _status(e) == 409);
      }
    });
  }

  Future<void> _complete() async {
    final ledger = _ledger;
    if (ledger == null || !ledger.completionPending || !_checked || _busy) {
      return;
    }
    if (!await _confirm(
      'Synchronize completion?',
      'Acknowledge the existing Jira results to the meeting service. Do not recreate any issue.',
    )) {
      return;
    }
    if (!_allowed || _busy || !_checked || !identical(ledger, _ledger)) return;
    await _run((token) async {
      try {
        final status = await _api.complete(
          ledger,
          token,
          explicitlyConfirmed: true,
        );
        if (!_valid(token)) return;
        setState(() => _acceptLedger(status));
        final latest = await _api.reloadMeeting(
          widget.meetingId,
          widget.meetingProjectKey,
          token,
        );
        if (_valid(token)) widget.onMeetingReloaded(latest);
      } catch (e) {
        if ({401, 403}.contains(_status(e))) rethrow;
        await _afterUncertain(token, reloadMeeting: _status(e) == 409);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    if (!_allowed) {
      return WorkspaceDetailScaffold(
        appBar: AppBar(title: const Text('Publication review')),
        body: const Center(child: Text('Publication access unavailable.')),
      );
    }
    return WorkspaceDetailScaffold(
      appBar: AppBar(
        title: const Text('Jira publication plan'),
        actions: [
          IconButton(
            tooltip: 'Refresh publication status',
            onPressed: _busy ? null : () => unawaited(_refresh()),
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760),
            child: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                const Text(
                  'Review the approved draft. Saving a plan does not send it to Jira.',
                ),
                if (_busy)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 12),
                    child: LinearProgressIndicator(),
                  ),
                if (_message != null)
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Text(_message!),
                    ),
                  ),
                if (_ledger != null)
                  MeetingPublicationLedgerCard(
                    ledger: _ledger!,
                    busy: _busy || !_checked,
                    onExecute: _api.canSendPlan(_ledger!) &&
                            _ledger!.revision == widget.revision
                        ? (i) => unawaited(_execute(i))
                        : null,
                    onRecover: (i, rearm) => unawaited(_recover(i, rearm)),
                    onComplete: () => unawaited(_complete()),
                  ),
                if (_ledger == null && _reloadRequired)
                  const Text(
                    'Reload is required before another preparation. No new request ID will be generated here.',
                  ),
                if (_ledger == null && _checked && !widget.canPrepare)
                  const Text(
                    'This draft is not available for a new publication plan.',
                  ),
                if (_prepared != null && _ledger == null)
                  _preparation(_prepared!),
                if (_ledger == null && widget.canPrepare)
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      OutlinedButton.icon(
                        onPressed: _canPrepare
                            ? () => unawaited(_prepare())
                            : null,
                        icon: const Icon(Icons.fact_check_outlined),
                        label: Text(
                          _prepared == null
                              ? 'Prepare publication'
                              : 'Refresh preparation',
                        ),
                      ),
                      if (_prepared != null)
                        FilledButton.icon(
                          onPressed: _canStage
                              ? () => unawaited(_stage())
                              : null,
                          icon: const Icon(Icons.save_outlined),
                          label: const Text('Stage reviewed plan'),
                        ),
                    ],
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _preparation(MeetingPublicationPreparation prepared) {
    final theme = Theme.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(prepared.title, style: theme.textTheme.titleLarge),
            if (MeetingPublicationRepository.webTrial) ...[
              SelectableText('Test request ID: ${prepared.request.requestId}'),
              if (!_api.canStagePlan(prepared))
                const Text('Preview only. Staging and sending are disabled for this plan.'),
            ],
            Text(
              'Jira project: ${prepared.projectKey} · Revision ${prepared.request.expectedRevision}',
            ),
            if (prepared.description != null)
              SelectableText(prepared.description!),
            if (prepared.acceptance.isNotEmpty) ...[
              const SizedBox(height: 12),
              Text('Acceptance criteria', style: theme.textTheme.titleSmall),
              for (final criterion in prepared.acceptance) Text('• $criterion'),
            ],
            const SizedBox(height: 12),
            _picker('Parent issue type', prepared.parentTypes, _parentId, (id) {
              _parentId = id;
            }),
            if (prepared.subtasks.isNotEmpty)
              _picker('Subtask issue type', prepared.subtaskTypes, _subtaskId, (
                id,
              ) {
                _subtaskId = id;
              }),
            for (final task in prepared.subtasks)
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        'Subtask ${task.ordinal + 1}: ${task.title}',
                        style: theme.textTheme.titleSmall,
                      ),
                      if (task.tag != null) Text('Tag: ${task.tag}'),
                      if (task.assignee != null)
                        Text('Suggested assignee: ${task.assignee}'),
                      for (final a in prepared.assignees.where(
                        (a) => a.ordinal == task.ordinal,
                      ))
                        _assignee(a),
                    ],
                  ),
                ),
              ),
            if (prepared.blockers.isNotEmpty) ...[
              Text('Review blockers', style: theme.textTheme.titleSmall),
              for (final b in prepared.blockers)
                ListTile(
                  leading: const Icon(Icons.warning_amber_outlined),
                  title: Text(b.message),
                  subtitle: Text(
                    [
                      if (b.field != null) b.field!,
                      if (b.detail != null) b.detail!,
                    ].join(' · '),
                  ),
                ),
            ],
            if (_dirty)
              const Text('Choices changed. Refresh preparation before staging.')
            else if (prepared.ready)
              const Text('Ready for staging. No Jira issue has been created.'),
          ],
        ),
      ),
    );
  }

  Widget _picker(
    String label,
    List<MeetingPublicationOption> options,
    String? value,
    void Function(String) select,
  ) {
    if (options.isEmpty) return Text('$label: ${value ?? 'Not selected'}');
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: InputDecorator(
        decoration: InputDecoration(
          labelText: label,
          border: const OutlineInputBorder(),
        ),
        child: DropdownButtonHideUnderline(
          child: DropdownButton<String>(
            isExpanded: true,
            value: options.any((o) => o.id == value) ? value : null,
            hint: const Text('Select an option'),
            items: [
              for (final o in options)
                DropdownMenuItem(
                  value: o.id,
                  child: Text(
                    '${o.name} (${o.id})',
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
            ],
            onChanged: !_canPrepare
                ? null
                : (id) {
                    if (id != null) {
                      setState(() {
                        select(id);
                        _dirty = true;
                      });
                    }
                  },
          ),
        ),
      ),
    );
  }

  Widget _assignee(MeetingPublicationAssignees a) {
    final selected = _choices[a.ordinal]?.accountId;
    final query =
        _searchText[a.ordinal] ??
        _choices[a.ordinal]?.search ??
        a.suggestedName ??
        '';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (a.selectedAccountId != null)
          Text('Verified account: ${a.selectedAccountId}'),
        _picker('Explicit Jira assignee', a.options, selected, (id) {
          _choices[a.ordinal] = MeetingPublicationChoice(
            ordinal: a.ordinal,
            accountId: id,
          );
        }),
        TextFormField(
          key: ValueKey('assignee-search-${a.ordinal}'),
          initialValue: query,
          enabled: _canPrepare,
          maxLength: 255,
          onChanged: (v) => _searchText[a.ordinal] = v,
          decoration: const InputDecoration(labelText: 'Search Jira users'),
        ),
        Wrap(
          spacing: 8,
          children: [
            TextButton(
              onPressed: !_canPrepare ? null : () => _search(a, 0),
              child: const Text('Search users'),
            ),
            if (a.nextStartAt != null)
              TextButton(
                onPressed: !_canPrepare
                    ? null
                    : () => _search(a, a.nextStartAt!),
                child: const Text('Next page'),
              ),
          ],
        ),
        if (a.searchLimited)
          const Text(
            'Select a Jira account explicitly; display names are not unique.',
          ),
      ],
    );
  }

  void _search(MeetingPublicationAssignees a, int start) {
    if (!_canPrepare) return;
    final previous = _choices[a.ordinal];
    final query = start == 0
        ? (_searchText[a.ordinal] ?? previous?.search ?? a.suggestedName ?? '')
        : (previous?.search ?? a.suggestedName ?? '');
    try {
      final choice = MeetingPublicationChoice(
        ordinal: a.ordinal,
        search: query,
        startAt: start,
      );
      setState(() {
        _choices[a.ordinal] = choice;
        _dirty = true;
      });
      unawaited(_prepare());
    } on FormatException catch (e) {
      setState(() => _message = e.message);
    }
  }
}
