import 'package:material_ui/material_ui.dart';

class JiraPreviewCard extends StatelessWidget {
  const JiraPreviewCard({super.key, required this.preview});

  final Map<String, dynamic> preview;

  static const visibleFields = {
    'summary': 'Summary',
    'workType': 'Work type',
    'description': 'Description',
    'acceptance': 'Acceptance criteria',
    'subtasks': 'Subtasks',
    'assignee': 'Assignee',
    'body': 'Comment',
    'status': 'Target status',
  };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    if (preview['status'] == 'clarification') {
      return Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Icon(Icons.help_outline),
              const SizedBox(height: 8),
              Text(
                'Jarvis needs clarification',
                style: theme.textTheme.titleMedium,
              ),
              const SizedBox(height: 8),
              SelectableText(
                preview['question']?.toString() ??
                    'More information is required.',
              ),
              const SizedBox(height: 8),
              const Text(
                'Update your instructions and generate a new preview.',
              ),
            ],
          ),
        ),
      );
    }

    final actions = preview['actions'];

    if (actions is! List || actions.isEmpty) {
      return const Text('Preview data is unavailable.');
    }

    final requiresExplicit =
        preview['requiresExplicitBulkOrDestructiveConfirmation'] == true;

    return Card(
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: colors.outlineVariant),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.preview, color: colors.primary),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'Proposed Jira changes',
                    style: theme.textTheme.titleLarge,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text('Project: ${preview['projectKey'] ?? 'Unavailable'}'),
            Text(
              'Total actions including subtasks: '
              '${preview['totalActionsIncludingSubtasks'] ?? 'Unavailable'}',
            ),
            Text(
              preview['persisted'] == true
                  ? 'Server-persisted preview'
                  : 'Temporary preview',
            ),
            if (preview['revision'] != null)
              Text('Revision: ${preview['revision']}'),
            if (requiresExplicit)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Text(
                  'Bulk or destructive changes require explicit '
                  'confirmation when execution becomes available.',
                  style: TextStyle(color: colors.error),
                ),
              ),
            const Divider(),
            for (final action in actions.whereType<Map>())
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Card(
                  elevation: 0,
                  color: colors.surfaceContainerLow,
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '${action['operation'] ?? 'Action'}'.toUpperCase(),
                          style: theme.textTheme.titleSmall,
                        ),
                        if (action['issueKey'] != null)
                          Text('${action['issueKey']}'),
                        for (final field in visibleFields.entries)
                          if (action[field.key] != null) ...[
                            const SizedBox(height: 8),
                            Text(
                              field.value,
                              style: theme.textTheme.labelMedium,
                            ),
                            if (action[field.key] is List)
                              for (final item in action[field.key] as List)
                                SelectableText('• $item')
                            else
                              SelectableText(action[field.key].toString()),
                          ],
                      ],
                    ),
                  ),
                ),
              ),
            const Divider(),
            Row(
              children: [
                Icon(Icons.lock_outline, color: colors.primary),
                const SizedBox(width: 8),
                const Expanded(
                  child: Text(
                    'Preview only. No Jira changes have been executed.',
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
