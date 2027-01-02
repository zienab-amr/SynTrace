import 'package:material_ui/material_ui.dart';
import '../../data/audit_entry.dart';

class AuditEntryCard extends StatelessWidget {
  const AuditEntryCard({super.key, required this.entry});
  final AuditEntry entry;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final local = entry.occurredAtUtc.toLocal();
    final l10n = MaterialLocalizations.of(context);
    final date =
        '${l10n.formatMediumDate(local)} · ${l10n.formatTimeOfDay(TimeOfDay.fromDateTime(local))}';
    final success = entry.statusCode >= 200 && entry.statusCode < 300;
    final details = entry.details;
    return Card(
      margin: const EdgeInsets.only(bottom: 6),
      child: ExpansionTile(
        key: ValueKey(entry.id),
        dense: true,
        tilePadding: const EdgeInsets.symmetric(horizontal: 11, vertical: 3),
        leading: Icon(
          success ? Icons.check_circle_outline : Icons.info_outline,
          color: success ? colors.primary : colors.error,
        ),
        title: Text(entry.title, style: theme.textTheme.titleSmall),
        subtitle: Wrap(
          spacing: 8,
          runSpacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(date),
            Chip(
              visualDensity: VisualDensity.compact,
              backgroundColor: success
                  ? colors.secondaryContainer
                  : colors.errorContainer,
              label: Text(
                '${success ? 'Succeeded' : 'Not successful'} · HTTP ${entry.statusCode}',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: success
                      ? colors.onSecondaryContainer
                      : colors.onErrorContainer,
                ),
              ),
            ),
          ],
        ),
        childrenPadding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
        expandedCrossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _Field(label: 'Operation', value: entry.operation),
          _Field(label: 'HTTP status', value: entry.statusCode.toString()),
          _Field(
            label: 'Performed by (employee ID)',
            value: entry.employeeId ?? 'Not recorded',
          ),
          if (entry.targetType != null)
            _Field(label: 'Target type', value: entry.targetType!),
          if (entry.targetId != null)
            _Field(label: 'Target ID', value: entry.targetId!),
          if (details != null) ...[
            if (details.module != null)
              _Field(label: 'Module', value: details.module!),
            _Field(
              label: 'Added · ${entry.changeType}',
              value: details.added.isEmpty ? 'None' : details.added.join('\n'),
            ),
            _Field(
              label: 'Removed · ${entry.changeType}',
              value: details.removed.isEmpty
                  ? 'None'
                  : details.removed.join('\n'),
            ),
          ] else
            const Text('No detailed change record available.'),
        ],
      ),
    );
  }
}

class _Field extends StatelessWidget {
  const _Field({required this.label, required this.value});
  final String label;
  final String value;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: Theme.of(context).textTheme.labelMedium),
        Text(value, softWrap: true),
      ],
    ),
  );
}
