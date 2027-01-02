import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import '../../cubit/jira/jira_cubit.dart';
import '../../cubit/jira/jira_state.dart';
import '../../../data/models/integration_model.dart';
import '../../../data/models/jira_sync_snapshot.dart';
import '../integration_card.dart';

class JiraSection extends StatelessWidget {
  const JiraSection({super.key});

  @override
  Widget build(BuildContext context) {
    return BlocConsumer<JiraCubit, JiraState>(
      listener: (context, state) {
        if (state is JiraError || state is JiraSyncQueued) {
          final message = state is JiraError
              ? state.message
              : (state as JiraSyncQueued).message;
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(SnackBar(content: Text(message)));
        }
      },
      builder: (context, state) {
        final cubit = context.read<JiraCubit>();
        if (state is JiraLoading) {
          return const Padding(
            padding: EdgeInsets.all(24),
            child: Center(child: CircularProgressIndicator()),
          );
        }
        if (!cubit.canReadStatus) {
          return const Text(
            'Connection status is unavailable under your current permissions.',
          );
        }
        final current = cubit.current;
        if (current.isEmpty) {
          return TextButton(
            onPressed: cubit.loadIntegrations,
            child: const Text('Load Jira status'),
          );
        }
        final integration = current.single;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            IntegrationCard(
              integration: integration,
              onConnect: integration.canModify && cubit.canConnect
                  ? () => cubit.connectJira()
                  : null,
              onDisconnect: integration.canModify && cubit.canDisconnect
                  ? cubit.disconnectJira
                  : null,
            ),
            if (cubit.usesCompanyConnection &&
                integration.status == IntegrationStatus.connected &&
                !integration.isFromCache)
              _JiraSyncDetails(
                snapshot: cubit.companySyncSnapshot,
                onSync: cubit.canSync && !cubit.isBusy
                    ? () => cubit.triggerJiraSync()
                    : null,
              ),
            if (!cubit.usesCompanyConnection &&
                integration.status == IntegrationStatus.connected &&
                !integration.isFromCache)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Card(
                  elevation: 0,
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Icon(
                              Icons.verified_user_outlined,
                              color: Theme.of(context).colorScheme.primary,
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                'Personal Jira authorization',
                                style: Theme.of(context).textTheme.titleSmall,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        const Text(
                          'Existing Jira connections may require renewed '
                          'authorization for future write operations.',
                        ),
                        const SizedBox(height: 6),
                        const Text(
                          'If reauthorization is required, disconnect '
                          'and reconnect only your personal Jira account. '
                          'Your company connection is separate.',
                        ),
                        const SizedBox(height: 8),
                        TextButton.icon(
                          onPressed: cubit.isBusy ? null : cubit.refresh,
                          icon: const Icon(Icons.refresh),
                          label: const Text('Refresh connection status'),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            if (!cubit.usesCompanyConnection && cubit.jiraIdentityAmbiguous)
              Text(
                'Your Jira identity could not be verified. Contact your organization manager.',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            if (cubit.usesCompanyConnection ||
                integration.status == IntegrationStatus.unknown ||
                integration.isFromCache ||
                integration.status == IntegrationStatus.connecting)
              TextButton.icon(
                onPressed: cubit.isBusy ? null : cubit.refresh,
                icon: const Icon(Icons.refresh),
                label: const Text('Refresh Jira status'),
              ),
          ],
        );
      },
    );
  }
}

class _JiraSyncDetails extends StatelessWidget {
  final JiraSyncSnapshot? snapshot;
  final VoidCallback? onSync;

  const _JiraSyncDetails({required this.snapshot, this.onSync});

  String _formatDate(BuildContext context, DateTime date) {
    final local = date.toLocal();
    final strings = MaterialLocalizations.of(context);
    return '${strings.formatMediumDate(local)} '
        '${strings.formatTimeOfDay(TimeOfDay.fromDateTime(local))}';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final data = snapshot;
    final published = data?.aiImportPublishedAt;
    final synced = data?.lastSyncedAt;
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'OAuth webhook: ${switch (data?.webhookRegistered) {
              true => 'Registered',
              false => 'Not registered',
              null => 'Unavailable',
            }}',
            style: theme.textTheme.labelMedium,
          ),
          const SizedBox(height: 6),
          Text(
            'Jira synchronization: ${data?.syncStatus.label ?? 'Unknown'}',
            style: theme.textTheme.labelMedium,
          ),
          if (synced != null)
            Text(
              'Last successful sync: ${_formatDate(context, synced)}',
              style: theme.textTheme.bodySmall,
            ),
          const SizedBox(height: 6),
          Text(
            published != null
                ? 'AI import queued: ${_formatDate(context, published)}'
                : data == null
                ? 'AI publication status unavailable'
                : 'AI import publication not reported',
            style: theme.textTheme.bodySmall,
          ),
          Text(
            'AI processing status is not yet confirmed.',
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          if (onSync != null) ...[
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: onSync,
              icon: const Icon(Icons.sync),
              label: const Text('Sync now'),
            ),
          ],
        ],
      ),
    );
  }
}
