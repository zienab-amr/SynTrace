import 'package:material_ui/material_ui.dart';

class JiraCreationCorrelationNotice extends StatelessWidget {
  const JiraCreationCorrelationNotice({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    return Container(
      margin: const EdgeInsets.symmetric(vertical: 12),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: colors.primaryContainer.withValues(alpha: 0.35),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: colors.outlineVariant),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.security_outlined, color: colors.primary),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Duplicate creation protection',
                  style: theme.textTheme.titleSmall,
                ),
                const SizedBox(height: 6),
                const Text(
                  'SynTrace will add a system correlation label '
                  'to newly created Jira issues.',
                ),
                const SizedBox(height: 6),
                const Text(
                  'This helps identify issues if an execution '
                  'outcome becomes unknown and reduces the risk '
                  'of duplicate creation.',
                ),
                const SizedBox(height: 6),
                Text(
                  'No Jira changes are made during this review.',
                  style: theme.textTheme.bodySmall,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
