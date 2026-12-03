import 'package:flutter/material.dart';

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
    return Semantics(
      label: 'Step ${currentStep + 1} of $totalSteps',
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            'STEP ${currentStep + 1} OF $totalSteps',
            style: theme.textTheme.labelSmall,
          ),
          const SizedBox(height: 5),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: LinearProgressIndicator(
                value: totalSteps > 0 ? (currentStep + 1) / totalSteps : 0,
                minHeight: 4,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
