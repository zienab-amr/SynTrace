import 'dart:async';

import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';
import 'package:syntrace/core/cache/cache_scope.dart';
import 'package:syntrace/core/cache/cache_session_guard.dart';
import 'package:syntrace/core/permissions/permission_runtime.dart';
import 'package:syntrace/core/services/current_user_service.dart';

import '../../data/jira_write/jira_confirmed_preview.dart';
import '../../data/jira_write/jira_execution_ledger.dart';
import '../../data/jira_write/jira_execution_policy.dart';
import '../../data/jira_write/jira_prepared_execution.dart';
import '../../data/jira_write/jira_write_repository.dart';
import '../../data/jira_write/jira_write_request.dart';
import 'jira_execution_ledger_card.dart';

enum _ExecutionOperation { prepare, stage, read }

class JiraExecutionManagementPanel extends StatefulWidget {
  const JiraExecutionManagementPanel({
    super.key,
    required this.previewId,
    required this.receipt,
    required this.request,
  });

  final String previewId;
  final JiraConfirmedPreview receipt;
  final JiraWriteRequest request;

  @override
  State<JiraExecutionManagementPanel> createState() =>
      _JiraExecutionManagementPanelState();
}

class _JiraExecutionManagementPanelState
    extends State<JiraExecutionManagementPanel> {
  final _repository = JiraWriteRepository();
  late final _access = PermissionRuntime.instance.cubit.state;

  CacheSessionGuard? _guard;
  StreamSubscription<dynamic>? _subscription;
  CancelToken? _token;

  JiraPreparedExecution? _prepared;
  JiraExecutionLedger? _ledger;

  bool _busy = false;
  bool _revoked = false;
  bool _mustRead = true;
  bool _requiresNewPreview = false;
  String? _error;

  bool get _allowed =>
      !_revoked &&
      _guard?.isValid == true &&
      identical(_access, PermissionRuntime.instance.cubit.state) &&
      JiraWritePolicy.canProposePlan(widget.request.actions, _access.allows);

  bool get _expired =>
      !widget.receipt.expiresAtUtc.isAfter(DateTime.now().toUtc());

  bool get _canPrepare =>
      _allowed &&
      !_busy &&
      !_expired &&
      !_mustRead &&
      !_requiresNewPreview &&
      _ledger?.historicalOnly == false &&
      _ledger?.isStaged == false;

  bool get _canStage => _canPrepare && _prepared != null;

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
  }

  void _checkAccess() {
    if (!mounted || _allowed || _revoked) return;

    _token?.cancel();

    setState(() {
      _revoked = true;
      _busy = false;
      _prepared = null;
      _ledger = null;
      _error = null;
    });
  }

  bool _valid(CancelToken token) =>
      mounted && _allowed && identical(token, _token) && !token.isCancelled;

  Future<void> _perform(_ExecutionOperation operation) async {
    if (!_allowed || _busy) return;

    if (operation == _ExecutionOperation.prepare && !_canPrepare) {
      return;
    }

    if (operation == _ExecutionOperation.stage && !_canStage) {
      return;
    }

    final reviewedPlan = _prepared;
    final token = CancelToken();

    _token?.cancel();
    _token = token;

    setState(() {
      _busy = true;
      _error = null;

      if (operation == _ExecutionOperation.prepare) {
        _prepared = null;
      }

      if (operation == _ExecutionOperation.read) {
        _prepared = null;
        _ledger = null;
        _mustRead = true;
      }
    });

    try {
      switch (operation) {
        case _ExecutionOperation.prepare:
          final prepared = await _repository.prepareExecution(
            previewId: widget.previewId,
            confirmedRevision: widget.receipt.revision,
            request: widget.request,
            token: token,
          );

          if (!_valid(token) || _expired) return;

          setState(() => _prepared = prepared);
          break;

        case _ExecutionOperation.stage:
          final ledger = await _repository.stageExecution(
            previewId: widget.previewId,
            confirmedRevision: widget.receipt.revision,
            request: widget.request,
            token: token,
          );

          if (!_valid(token)) return;

          if (reviewedPlan == null ||
              ledger.planFingerprint != reviewedPlan.planFingerprint ||
              ledger.steps.length != reviewedPlan.steps.length) {
            throw const FormatException(
              'Staged plan does not match the prepared plan.',
            );
          }

          for (var i = 0; i < ledger.steps.length; i++) {
            final actual = ledger.steps[i].step;
            final expected = reviewedPlan.steps[i];

            if (actual.stepIndex != expected.stepIndex ||
                actual.actionIndex != expected.actionIndex ||
                actual.operation != expected.operation ||
                actual.issueKey != expected.issueKey ||
                actual.parentStepIndex != expected.parentStepIndex) {
              throw const FormatException('Staged execution step changed.');
            }
          }

          setState(() {
            _ledger = ledger;
            _prepared = null;
            _mustRead = false;
          });
          break;

        case _ExecutionOperation.read:
          final ledger = await _repository.readExecution(
            previewId: widget.previewId,
            confirmedRevision: widget.receipt.revision,
            request: widget.request,
            token: token,
          );

          if (!_valid(token)) return;

          setState(() {
            _ledger = ledger;
            _prepared = null;
            _mustRead = false;
          });
          break;
      }
    } catch (error) {
      if (!_valid(token)) return;

      final status = error is JiraWriteFailure ? error.status : 0;

      setState(() {
        _prepared = null;
        _ledger = null;
        _mustRead = true;

        if (const {401, 403, 404}.contains(status)) {
          _revoked = true;
          _error = null;
        } else {
          if (status == 409 && operation == _ExecutionOperation.prepare) {
            _requiresNewPreview = true;
          }

          _error = operation == _ExecutionOperation.stage
              ? 'Staging outcome could not be verified. '
                    'Refresh the ledger before taking another action.'
              : error is JiraWriteFailure
              ? error.message
              : 'Execution status could not be verified.';
        }
      });
    } finally {
      if (mounted && identical(_token, token)) {
        setState(() => _busy = false);
      }
    }
  }

  bool _canExecuteStep(JiraExecutionLedgerStep entry) {
    final ledger = _ledger;
    if (ledger == null ||
        !_allowed ||
        _busy ||
        _mustRead ||
        _expired ||
        !ledger.executionEnabled) {
      return false;
    }

    return JiraExecutionPolicy.isEligibleStep(
      ledger: ledger,
      stepIndex: entry.step.stepIndex,
      expiresAtUtc: widget.receipt.expiresAtUtc,
      now: DateTime.now().toUtc(),
    );
  }

  bool _canRecoverStep(JiraExecutionLedgerStep entry) =>
      _ledger != null &&
      _allowed &&
      !_busy &&
      !_ledger!.historicalOnly &&
      (entry.state == 'unknown' || entry.recoveryEligible);

  bool _canRearmStep(JiraExecutionLedgerStep entry) {
    final ledger = _ledger;
    if (ledger == null ||
        !_allowed ||
        _busy ||
        ledger.historicalOnly ||
        entry.state != 'notSent') {
      return false;
    }

    final index = entry.step.stepIndex;
    return ledger.steps.take(index).every((item) => item.state == 'succeeded') &&
        ledger.steps.skip(index + 1).every((item) => item.state == 'pending');
  }

  Future<void> _confirmAndExecuteStep(JiraExecutionLedgerStep entry) async {
    if (!_canExecuteStep(entry) || _ledger == null) return;

    final accepted = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Send one Jira step?'),
        content: Text(
          'Send exactly one ${entry.step.operation.toUpperCase()} step '
          'for ${entry.step.issueKey ?? 'the reviewed new issue'} to Jira? '
          'Later steps will not be sent automatically. If the result is '
          'uncertain, SynTrace will reconcile the ledger before another attempt.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Send this step'),
          ),
        ],
      ),
    );

    if (!mounted || accepted != true || !_canExecuteStep(entry)) return;

    final ledger = _ledger!;
    if (!JiraExecutionPolicy.canExecute(
      ledger: ledger,
      stepIndex: entry.step.stepIndex,
      expiresAtUtc: widget.receipt.expiresAtUtc,
      now: DateTime.now().toUtc(),
      explicitlyConfirmed: true,
      hasCurrentAuthorization: _allowed,
    )) {
      return;
    }

    final token = CancelToken();
    _token?.cancel();
    _token = token;
    setState(() {
      _busy = true;
      _error = null;
      _prepared = null;
    });

    try {
      final updated = await _repository.executeStep(
        ledger: ledger,
        stepIndex: entry.step.stepIndex,
        request: widget.request,
        token: token,
      );
      if (!_valid(token)) return;
      setState(() {
        _ledger = updated;
        _mustRead = false;
      });
    } catch (error) {
      if (!_valid(token)) return;
      JiraExecutionLedger? observed;
      try {
        observed = await _repository.readExecution(
          previewId: ledger.previewId,
          confirmedRevision: ledger.revision,
          request: widget.request,
          token: token,
        );
      } catch (_) {
        // Keep the outcome explicitly unknown until the ledger can be reloaded.
      }
      if (!_valid(token)) return;
      setState(() {
        _ledger = observed;
        _mustRead = observed == null;
        _error = observed == null
            ? 'The Jira outcome could not be confirmed. Refresh the ledger before taking another action.'
            : 'The step response was not confirmed. The server ledger was reloaded; do not resend unless it explicitly remains pending.';
      });
    } finally {
      if (mounted && identical(_token, token)) {
        setState(() => _busy = false);
      }
    }
  }

  Future<void> _confirmRecovery(
    JiraExecutionLedgerStep entry, {
    required bool rearmNotSent,
  }) async {
    final eligible = rearmNotSent
        ? _canRearmStep(entry)
        : _canRecoverStep(entry);
    if (!eligible || _ledger == null) return;

    final accepted = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(rearmNotSent ? 'Re-arm an unsent Jira step?' : 'Reconcile Jira outcome?'),
        content: Text(
          rearmNotSent
              ? 'The server recorded that this step was not sent. Re-arming only prepares the step again; it does not send a Jira request. You must confirm a separate Send action.'
              : 'Check Jira for the result of the previous attempt. This action does not send or repeat a mutation. If the result cannot be proven, the step remains blocked for manual review.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(rearmNotSent ? 'Re-arm step' : 'Reconcile'),
          ),
        ],
      ),
    );

    if (!mounted || accepted != true || _ledger == null) return;
    if (rearmNotSent ? !_canRearmStep(entry) : !_canRecoverStep(entry)) return;

    final ledger = _ledger!;
    final token = CancelToken();
    _token?.cancel();
    _token = token;
    setState(() {
      _busy = true;
      _error = null;
      _prepared = null;
    });

    try {
      await _repository.recoverExecution(
        ledger: ledger,
        stepIndex: entry.step.stepIndex,
        request: widget.request,
        token: token,
        rearmNotSent: rearmNotSent,
        explicitlyConfirmed: true,
      );
      if (!_valid(token)) return;
      final updated = await _repository.readExecution(
        previewId: ledger.previewId,
        confirmedRevision: ledger.revision,
        request: widget.request,
        token: token,
      );
      if (!_valid(token)) return;
      setState(() {
        _ledger = updated;
        _mustRead = false;
      });
    } catch (error) {
      if (!_valid(token)) return;
      JiraExecutionLedger? observed;
      try {
        observed = await _repository.readExecution(
          previewId: ledger.previewId,
          confirmedRevision: ledger.revision,
          request: widget.request,
          token: token,
        );
      } catch (_) {}
      if (!_valid(token)) return;
      setState(() {
        _ledger = observed;
        _mustRead = observed == null;
        _error = error is JiraWriteFailure
            ? error.message
            : 'Recovery could not be confirmed. Reload the ledger before another action.';
      });
    } finally {
      if (mounted && identical(_token, token)) {
        setState(() => _busy = false);
      }
    }
  }

  Future<void> _confirmStage() async {
    if (!_canStage) return;

    final prepared = _prepared;

    final accepted = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Save execution plan?'),
        content: Text(
          'Save ${prepared!.steps.length} reviewed steps '
          'to the server execution ledger? '
          'No external Jira execution will be started.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Save plan'),
          ),
        ],
      ),
    );

    if (!mounted ||
        accepted != true ||
        !_canStage ||
        !identical(prepared, _prepared)) {
      return;
    }

    await _perform(_ExecutionOperation.stage);
  }

  @override
  Widget build(BuildContext context) {
    if (!_allowed) {
      return const Text('Execution plan access unavailable.');
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 12),
        Text(
          'Execution management',
          style: Theme.of(context).textTheme.titleLarge,
        ),
        const Text('Preparation and staging do not execute Jira changes.'),
        if (_busy) ...[
          const SizedBox(height: 12),
          const LinearProgressIndicator(),
        ],
        if (_error != null)
          Padding(
            padding: const EdgeInsets.all(12),
            child: Text(
              _error!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ),
        if (_expired)
          const Text(
            'Confirmation expired. Start a new preview to prepare a plan.',
          ),
        if (_requiresNewPreview)
          const Text(
            'The confirmed plan could not be revalidated. '
            'Start a new preview and review it again.',
          ),
        if (_ledger != null)
          JiraExecutionLedgerCard(
            ledger: _ledger!,
            canExecuteStep: _canExecuteStep,
            canRecoverStep: _canRecoverStep,
            canRearmStep: _canRearmStep,
            onExecuteStep: _confirmAndExecuteStep,
            onRecoverStep: (entry) => _confirmRecovery(entry, rearmNotSent: false),
            onRearmStep: (entry) => _confirmRecovery(entry, rearmNotSent: true),
          ),
        if (_prepared != null && !_expired)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Prepared plan',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  Text('Revision ${_prepared!.revision}'),
                  Text('${_prepared!.steps.length} ordered steps'),
                  const SizedBox(height: 8),
                  for (final step in _prepared!.steps)
                    ListTile(
                      leading: CircleAvatar(
                        child: Text('${step.stepIndex + 1}'),
                      ),
                      title: Text(step.operation.toUpperCase()),
                      subtitle: Text(
                        [
                          if (step.issueKey != null) step.issueKey!,
                          if (step.parentStepIndex != null)
                            'Depends on step ${step.parentStepIndex! + 1}',
                        ].join(' / '),
                      ),
                    ),
                  const Text('Prepared - not executed.'),
                ],
              ),
            ),
          ),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            OutlinedButton.icon(
              onPressed: _busy
                  ? null
                  : () => _perform(_ExecutionOperation.read),
              icon: const Icon(Icons.refresh),
              label: const Text('Refresh ledger'),
            ),
            if (_ledger?.isStaged != true)
              OutlinedButton.icon(
                onPressed: _canPrepare
                    ? () => _perform(_ExecutionOperation.prepare)
                    : null,
                icon: const Icon(Icons.fact_check_outlined),
                label: const Text('Prepare plan'),
              ),
            if (_prepared != null)
              FilledButton.icon(
                onPressed: _canStage ? _confirmStage : null,
                icon: const Icon(Icons.save_outlined),
                label: const Text('Stage plan'),
              ),
          ],
        ),
        const SizedBox(height: 12),
        Text(
          _ledger?.executionEnabled == true
              ? 'Staging dispatch is enabled for this Jira project. Every mutation requires a separate explicit step confirmation.'
              : 'Jira Write dispatch is disabled for this environment or project. The plan can be prepared and staged, but no mutation will be sent.',
        ),
      ],
    );
  }

  @override
  void dispose() {
    _token?.cancel();
    _subscription?.cancel();

    CurrentUserService.instance.userNotifier.removeListener(_checkAccess);

    _prepared = null;
    _ledger = null;

    super.dispose();
  }
}
