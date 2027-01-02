import 'package:material_ui/material_ui.dart';

import '../../data/jira_write/jira_execution_ledger.dart';
import '../../data/jira_write/jira_execution_state.dart';

class JiraExecutionLedgerCard extends StatelessWidget {
  const JiraExecutionLedgerCard({
    super.key,
    required this.ledger,
    this.canExecuteStep,
    this.canRecoverStep,
    this.canRearmStep,
    this.onExecuteStep,
    this.onRecoverStep,
    this.onRearmStep,
  });

  final JiraExecutionLedger ledger;
  final bool Function(JiraExecutionLedgerStep entry)? canExecuteStep;
  final bool Function(JiraExecutionLedgerStep entry)? canRecoverStep;
  final bool Function(JiraExecutionLedgerStep entry)? canRearmStep;
  final ValueChanged<JiraExecutionLedgerStep>? onExecuteStep;
  final ValueChanged<JiraExecutionLedgerStep>? onRecoverStep;
  final ValueChanged<JiraExecutionLedgerStep>? onRearmStep;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    return Card(
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: colors.outlineVariant),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(Icons.storage_outlined, color: colors.primary),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    'Execution ledger',
                    style: theme.textTheme.titleLarge,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Text('Project: ${ledger.projectKey}'),
            Text('Confirmed revision: ${ledger.revision}'),
            if (ledger.historicalOnly)
              Container(
                margin: const EdgeInsets.symmetric(vertical: 12),
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: colors.secondaryContainer,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  'Historical execution record. '
                  'Some Jira identifiers are hidden because '
                  'live access could not be verified.',
                  style: TextStyle(color: colors.onSecondaryContainer),
                ),
              ),
            Text(ledger.isStaged ? 'Persisted plan' : 'Not staged'),
            const SizedBox(height: 16),
            Text(
              JiraExecutionState.label(ledger.executionState),
              style: theme.textTheme.titleMedium,
            ),
            if (ledger.isStaged) ...[
              const SizedBox(height: 12),
              LinearProgressIndicator(
                value: ledger.steps.isEmpty
                    ? 0
                    : ledger.succeededCount / ledger.steps.length,
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  Chip(label: Text('${ledger.steps.length} total')),
                  Chip(label: Text('${ledger.succeededCount} succeeded')),
                  Chip(label: Text('${ledger.pendingCount} pending')),
                  if (ledger.unknownCount > 0)
                    Chip(label: Text('${ledger.unknownCount} unknown')),
                ],
              ),
            ],
            if (ledger.requiresReconciliation)
              Container(
                margin: const EdgeInsets.symmetric(vertical: 12),
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: colors.errorContainer,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  'One or more Jira outcomes are unknown. '
                  'Reconciliation is required. Do not repeat these operations.',
                  style: TextStyle(color: colors.onErrorContainer),
                ),
              ),
            for (final entry in ledger.steps)
              _LedgerStepTile(
                entry: entry,
                canExecute: canExecuteStep?.call(entry) ?? false,
                canRecover: canRecoverStep?.call(entry) ?? false,
                canRearm: canRearmStep?.call(entry) ?? false,
                onExecute: onExecuteStep == null ? null : () => onExecuteStep!(entry),
                onRecover: onRecoverStep == null ? null : () => onRecoverStep!(entry),
                onRearm: onRearmStep == null ? null : () => onRearmStep!(entry),
              ),
            const Divider(),
            Text(
              ledger.executed
                  ? 'All steps are recorded as succeeded.'
                  : 'The complete execution has not succeeded.',
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Icon(
                  ledger.executionEnabled ? Icons.verified_user_outlined : Icons.lock_outline,
                  color: ledger.executionEnabled ? colors.primary : colors.onSurfaceVariant,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    ledger.executionEnabled
                        ? 'Staging dispatch is enabled for this project. Each step still requires explicit confirmation.'
                        : 'Dispatch is disabled for this environment or project. No Jira mutation has been sent.',
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _LedgerStepTile extends StatelessWidget {
  const _LedgerStepTile({
    required this.entry,
    required this.canExecute,
    required this.canRecover,
    required this.canRearm,
    this.onExecute,
    this.onRecover,
    this.onRearm,
  });

  final JiraExecutionLedgerStep entry;
  final bool canExecute;
  final bool canRecover;
  final bool canRearm;
  final VoidCallback? onExecute;
  final VoidCallback? onRecover;
  final VoidCallback? onRearm;

  IconData get _icon => switch (entry.state) {
    'succeeded' => Icons.check_circle_outline,
    'claimed' => Icons.lock_clock_outlined,
    'sending' => Icons.sync,
    'rejected' => Icons.cancel_outlined,
    'notSent' => Icons.block,
    'unknown' => Icons.help_outline,
    _ => Icons.schedule,
  };

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final step = entry.step;

    return Card(
      elevation: 0,
      color: colors.surfaceContainerLow,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                CircleAvatar(child: Text('${step.stepIndex + 1}')),
                const SizedBox(width: 10),
                Expanded(child: Text(step.operation.toUpperCase())),
                Icon(_icon),
              ],
            ),
            const SizedBox(height: 8),
            Text(JiraExecutionState.label(entry.state)),
            if (entry.recoveryEligible)
              const Padding(
                padding: EdgeInsets.only(top: 8),
                child: Text(
                  'The server reports that this attempt is eligible for explicit recovery.',
                ),
              ),
            if (entry.state == 'notSent')
              const Text('The operation was not sent. It is never retried automatically.'),
            if (entry.state == 'unknown')
              const Text(
                'The outcome is uncertain. Reconcile it before deciding what to do next.',
              ),
            if (step.issueKey != null) Text('Target: ${step.issueKey}'),
            if (step.parentStepIndex != null)
              Text('Depends on step ${step.parentStepIndex! + 1}'),
            if (entry.resultIssueKey != null)
              Text('Result issue: ${entry.resultIssueKey}'),
            if (entry.resultCommentId != null)
              Text('Comment ID: ${entry.resultCommentId}'),
            if (entry.httpStatus != null)
              Text('HTTP status: ${entry.httpStatus}'),
            if (entry.attemptStartedAtUtc != null)
              Text('Started: ${entry.attemptStartedAtUtc!.toLocal()}'),
            if (entry.completedAtUtc != null)
              Text('Completed: ${entry.completedAtUtc!.toLocal()}'),
            if (canExecute && onExecute != null)
              Align(
                alignment: Alignment.centerRight,
                child: FilledButton.icon(
                  onPressed: onExecute,
                  icon: const Icon(Icons.send_outlined),
                  label: const Text('Send this step'),
                ),
              ),
            if ((entry.state == 'unknown' || entry.recoveryEligible) &&
                onRecover != null)
              Align(
                alignment: Alignment.centerRight,
                child: OutlinedButton.icon(
                  onPressed: canRecover ? onRecover : null,
                  icon: const Icon(Icons.manage_search),
                  label: const Text('Reconcile with Jira'),
                ),
              ),
            if (entry.state == 'notSent' && onRearm != null)
              Align(
                alignment: Alignment.centerRight,
                child: OutlinedButton.icon(
                  onPressed: canRearm ? onRearm : null,
                  icon: const Icon(Icons.refresh),
                  label: const Text('Re-arm unsent step'),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
