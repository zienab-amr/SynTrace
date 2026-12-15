import 'package:flutter/material.dart';

import '../../data/jira_write/jira_execution_ledger.dart';
import '../../data/jira_write/jira_execution_state.dart';

class JiraExecutionLedgerCard extends StatelessWidget {
  const JiraExecutionLedgerCard({super.key, required this.ledger});

  final JiraExecutionLedger ledger;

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
            for (final entry in ledger.steps) _LedgerStepTile(entry: entry),
            const Divider(),
            Text(
              ledger.executed
                  ? 'All steps are recorded as succeeded.'
                  : 'The complete execution has not succeeded.',
            ),
            const SizedBox(height: 8),
            const Row(
              children: [
                Icon(Icons.lock_outline),
                SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Starting external execution is currently disabled.',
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
  const _LedgerStepTile({required this.entry});

  final JiraExecutionLedgerStep entry;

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
                  'Recovery eligible. Recovery controls are '
                  'pending final security validation.',
                ),
              ),
            if (entry.state == 'notSent')
              const Text('The operation was not sent. No automatic retry.'),
            if (entry.state == 'unknown')
              const Text(
                'The outcome is uncertain. Do not repeat the operation.',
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
          ],
        ),
      ),
    );
  }
}
