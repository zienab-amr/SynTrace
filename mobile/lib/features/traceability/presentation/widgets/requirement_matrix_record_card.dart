import 'package:material_ui/material_ui.dart';

/// A compact alternative to the desktop matrix. Evidence widgets are supplied
/// by the same presentation path as the table to preserve its data semantics.
class RequirementMatrixRecordCard extends StatelessWidget {
  const RequirementMatrixRecordCard({
    super.key,
    required this.requirement,
    required this.source,
    required this.sections,
    required this.onOpen,
    this.onGraph,
  });

  final String requirement, source;
  final List<({String title, Widget content})> sections;
  final VoidCallback onOpen;
  final VoidCallback? onGraph;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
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
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.fact_check_outlined, color: colors.primary),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(requirement, style: theme.textTheme.titleMedium),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              source,
              style: theme.textTheme.bodySmall?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 12),
            ExpansionTile(
              title: const Text('Evidence overview'),
              tilePadding: EdgeInsets.zero,
              shape: const Border(),
              collapsedShape: const Border(),
              children: [
                for (final section in sections)
                  Container(
                    width: double.infinity,
                    margin: const EdgeInsets.only(bottom: 8),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: colors.surfaceContainerLow,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(section.title, style: theme.textTheme.titleSmall),
                        Align(
                          alignment: Alignment.centerLeft,
                          child: section.content,
                        ),
                      ],
                    ),
                  ),
              ],
            ),
            const Divider(),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton(
                  onPressed: onOpen,
                  child: const Text('Open requirement'),
                ),
                if (onGraph != null)
                  OutlinedButton.icon(
                    onPressed: onGraph,
                    icon: const Icon(Icons.account_tree_outlined),
                    label: const Text('View graph'),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
