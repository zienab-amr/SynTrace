import 'package:material_ui/material_ui.dart';

class OnboardingProgress extends StatelessWidget {
  final int currentStep;
  final int totalSteps;
  const OnboardingProgress({
    super.key,
    required this.currentStep,
    required this.totalSteps,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final reduced = MediaQuery.disableAnimationsOf(context);
    return Semantics(
      label: 'Step ${currentStep + 1} of $totalSteps',
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            'STEP ${currentStep + 1} OF $totalSteps',
            style: theme.textTheme.labelSmall?.copyWith(
              letterSpacing: 1.1,
              fontWeight: FontWeight.w700,
              color: colors.primary,
            ),
          ),
          const SizedBox(height: 5),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Row(
              children: [
                for (var step = 0; step < totalSteps; step++) ...[
                  if (step > 0) const SizedBox(width: 5),
                  Expanded(
                    child: AnimatedContainer(
                      duration: reduced ? Duration.zero
                          : const Duration(milliseconds: 180),
                      height: 5,
                      decoration: BoxDecoration(
                        color: step <= currentStep
                            ? colors.primary
                            : colors.outlineVariant,
                        borderRadius: BorderRadius.circular(6),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}
