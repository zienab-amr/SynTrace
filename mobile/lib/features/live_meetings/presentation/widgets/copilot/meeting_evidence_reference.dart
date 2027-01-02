import 'package:material_ui/material_ui.dart';

class MeetingEvidenceReference extends StatelessWidget {
  const MeetingEvidenceReference({super.key, required this.reference});

  final Object? reference;

  @override
  Widget build(BuildContext context) {
    final data = reference;

    if (data is! Map) {
      return const SizedBox.shrink();
    }

    final type = data['type'];
    final id = data['id'];
    final text = data['text'];
    final where = data['where'];

    if (type is! String ||
        type.trim().isEmpty ||
        id is! String ||
        id.trim().isEmpty ||
        text is! String ||
        text.trim().isEmpty) {
      return const SizedBox.shrink();
    }

    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    return Container(
      margin: const EdgeInsets.only(top: 12),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: colors.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: colors.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.menu_book_outlined, size: 18, color: colors.primary),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Related reference',
                  style: theme.textTheme.titleSmall,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(type, style: theme.textTheme.labelSmall),
          Material(
            type: MaterialType.transparency,
            child: ExpansionTile(
              tilePadding: EdgeInsets.zero,
              title: const Text('View source evidence'),
              children: [
                SelectableText(text),
                const SizedBox(height: 8),
                if (where is String && where.trim().isNotEmpty)
                  SelectableText(
                    'Location: $where',
                    style: theme.textTheme.bodySmall,
                  ),
                SelectableText(
                  'Reference ID: $id',
                  style: theme.textTheme.labelSmall,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
