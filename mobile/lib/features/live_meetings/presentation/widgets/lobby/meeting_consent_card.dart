import 'package:material_ui/material_ui.dart';

class MeetingConsentCard extends StatelessWidget {
  const MeetingConsentCard({
    super.key,
    required this.value,
    required this.onChanged,
  });
  final bool? value;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.surfaceContainer,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: colors.outlineVariant),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(Icons.shield_outlined, color: colors.primary),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'Transcription & privacy',
                    style: theme.textTheme.titleMedium,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              'Allow Jarvis to transcribe and analyze your spoken contributions. You can join without granting consent.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 12),
            for (final option in [true, false]) ...[
              Semantics(
                selected: value == option,
                child: OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    alignment: Alignment.centerLeft,
                    backgroundColor: value == option
                        ? colors.primaryContainer
                        : null,
                    foregroundColor: value == option
                        ? colors.onPrimaryContainer
                        : colors.onSurface,
                    side: BorderSide(
                      color: value == option
                          ? colors.primary
                          : colors.outlineVariant,
                    ),
                    minimumSize: const Size(0, 48),
                  ),
                  onPressed: onChanged == null
                      ? null
                      : () => onChanged!(option),
                  icon: Icon(
                    value == option
                        ? Icons.check_circle_outline
                        : Icons.radio_button_unchecked,
                  ),
                  label: Text(
                    option ? 'Allow transcription' : 'Join without consent',
                  ),
                ),
              ),
              if (option) const SizedBox(height: 6),
            ],
          ],
        ),
      ),
    );
  }
}
