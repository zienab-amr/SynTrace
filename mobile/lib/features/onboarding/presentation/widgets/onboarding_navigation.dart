import 'package:material_ui/material_ui.dart';

class OnboardingNavigation extends StatelessWidget {
  final bool canGoBack;
  final bool canGoNext;
  final bool isLastStep;
  final VoidCallback onBack;
  final VoidCallback onNext;
  final VoidCallback? onSkip;

  const OnboardingNavigation({
    super.key,
    required this.canGoBack,
    required this.canGoNext,
    required this.isLastStep,
    required this.onBack,
    required this.onNext,
    this.onSkip,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
      child: Align(
        alignment: AlignmentDirectional.centerEnd,
        child: Wrap(
          alignment: WrapAlignment.end,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 4,
          runSpacing: 4,
          children: [
            if (canGoBack)
              TextButton(onPressed: onBack, child: const Text('Back')),
            if (onSkip != null)
              TextButton(onPressed: onSkip, child: const Text('Skip')),
            FilledButton.icon(
              onPressed: canGoNext ? onNext : null,
              style: FilledButton.styleFrom(
                minimumSize: const Size(100, 44),
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 10,
                ),
              ),
              icon: Icon(
                isLastStep ? Icons.check : Icons.arrow_forward,
                size: 18,
              ),
              label: Text(isLastStep ? 'Get Started' : 'Next'),
            ),
          ],
        ),
      ),
    );
  }
}
