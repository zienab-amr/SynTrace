import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

class MicrophoneLevelMeter extends StatelessWidget {
  const MicrophoneLevelMeter({
    super.key,
    required this.levels,
    required this.active,
  });

  final ValueListenable<List<double>> levels;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: colors.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(16),
      ),
      child: ValueListenableBuilder<List<double>>(
        valueListenable: levels,
        builder: (context, values, _) {
          final available = active && values.isNotEmpty;
          final bars = available ? values : List<double>.filled(15, 0);

          return Column(
            children: [
              Row(
                children: [
                  Icon(
                    active ? Icons.mic : Icons.mic_off,
                    color: active ? colors.primary : colors.onSurfaceVariant,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Microphone test',
                          style: Theme.of(context).textTheme.titleSmall,
                        ),
                        Text(
                          !active
                              ? 'Microphone is off'
                              : available
                              ? 'Speak to check your microphone'
                              : 'Waiting for audio measurement',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              SizedBox(
                height: 48,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    for (final value in bars)
                      Expanded(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 2),
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 80),
                            height: 4 + value * 44,
                            decoration: BoxDecoration(
                              color: available
                                  ? colors.primary
                                  : colors.outlineVariant,
                              borderRadius: BorderRadius.circular(8),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              Text(
                'Audio preview stays on your device.',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          );
        },
      ),
    );
  }
}
