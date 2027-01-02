import 'package:material_ui/material_ui.dart';
import 'package:syntrace/features/meetings/data/models/meeting_publication_models.dart';

class MeetingPublicationLedgerCard extends StatelessWidget {
  const MeetingPublicationLedgerCard({
    super.key,
    required this.ledger,
    required this.busy,
    required this.onRecover,
    required this.onComplete,
    this.onExecute,
  });
  final MeetingPublicationStatus ledger;
  final bool busy;
  final void Function(int index, bool rearm) onRecover;
  final VoidCallback onComplete;
  final ValueChanged<int>? onExecute;

  String get _status => switch (ledger.state) {
    'staged' => 'Plan saved — not executed',
    'inProgress' => 'Attempt active',
    'partial' => 'Partially published',
    'outcomeUnknown' => 'Outcome uncertain — reconciliation required',
    'stopped' => 'Execution stopped',
    'completionPending' =>
      'Jira issues created — completion synchronization pending',
    'completed' => 'Publication completed and synchronized',
    _ => 'Status unavailable',
  };
  String _stepState(String s) => switch (s) {
    'pending' => 'Pending',
    'claimed' => 'Claimed',
    'sending' => 'Sending',
    'succeeded' => 'Succeeded',
    'rejected' => 'Rejected',
    'notSent' => 'Not sent',
    'unknown' => 'Outcome unknown',
    _ => 'Unavailable',
  };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final succeeded = ledger.steps.where((s) => s.state == 'succeeded').length;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Publication ledger', style: theme.textTheme.titleLarge),
            Text('Approved revision ${ledger.revision}'),
            const SizedBox(height: 8),
            Text(_status, style: theme.textTheme.titleMedium),
            const SizedBox(height: 12),
            LinearProgressIndicator(value: succeeded / ledger.steps.length),
            Text('$succeeded of ${ledger.steps.length} steps succeeded'),
            if (ledger.state == 'outcomeUnknown')
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 12),
                child: Text(
                  'An earlier attempt may already have created an issue. Do not retry or start a new publication.',
                ),
              ),
            for (final step in ledger.steps)
              Card(
                color: colors.surfaceContainerLow,
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        step.index == 0
                            ? 'Parent issue'
                            : 'Subtask ${step.index}',
                        style: theme.textTheme.titleSmall,
                      ),
                      Text(_stepState(step.state)),
                      if (step.resultIssueKey != null)
                        SelectableText(step.resultIssueKey!),
                      if (step.attemptStartedAt != null)
                        Text('Attempt: ${step.attemptStartedAt!.toLocal()}'),
                      if (step.recoveryEligible &&
                          {'claimed', 'sending'}.contains(step.state))
                        const Text(
                          'Recovery eligible after the server grace period.',
                        ),
                      if (step.state == 'notSent')
                        const Text(
                          'This operation was not sent. No automatic retry.',
                        ),
                      if (onExecute != null && ledger.canExecute(step.index))
                        FilledButton.icon(
                          onPressed: busy ? null : () => onExecute!(step.index),
                          icon: const Icon(Icons.send_outlined),
                          label: const Text('Send this step to Jira'),
                        ),
                      if (ledger.canRecover(step.index))
                        TextButton.icon(
                          onPressed: busy
                              ? null
                              : () => onRecover(step.index, false),
                          icon: const Icon(Icons.manage_search),
                          label: const Text('Review recovery'),
                        ),
                      if (ledger.canRecover(step.index, rearm: true))
                        OutlinedButton(
                          onPressed: busy
                              ? null
                              : () => onRecover(step.index, true),
                          child: const Text('Rearm unsent step'),
                        ),
                    ],
                  ),
                ),
              ),
            if (ledger.completionPending) ...[
              const Text(
                'Do not recreate any issue. Synchronize the existing results only.',
              ),
              FilledButton(
                onPressed: busy ? null : onComplete,
                child: const Text('Synchronize completion'),
              ),
            ],
            const SizedBox(height: 12),
            if (!ledger.published && (!ledger.enabled || onExecute == null))
              const Text('External Jira execution remains disabled.'),
          ],
        ),
      ),
    );
  }
}
