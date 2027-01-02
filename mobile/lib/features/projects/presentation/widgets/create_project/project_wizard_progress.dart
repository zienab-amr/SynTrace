import 'package:material_ui/material_ui.dart';

class ProjectWizardProgress extends StatelessWidget {
  final int currentStep;

  const ProjectWizardProgress({super.key, required this.currentStep});

  static const _steps = ['Details', 'Team', 'Integrations', 'Review'];

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    final reduced = MediaQuery.disableAnimationsOf(context);
    final duration = reduced ? Duration.zero : const Duration(milliseconds: 180);
    final compact = MediaQuery.sizeOf(context).width < 600 ||
        MediaQuery.sizeOf(context).height < 540 ||
        MediaQuery.textScalerOf(context).scale(14) > 18;
    if (compact) {
      final step = currentStep.clamp(0, _steps.length - 1).toInt();
      return Padding(
        padding: const EdgeInsets.only(top: 4, bottom: 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Semantics(
              header: true,
              child: Text(
                'Step ${step + 1} of ${_steps.length}   ·   ${_steps[step]}',
                style: Theme.of(context).textTheme.labelLarge?.copyWith(
                  color: scheme.primary, fontWeight: FontWeight.w700,
                ),
              ),
            ),
            const SizedBox(height: 8),
            Row(children: [
              for (var i = 0; i < _steps.length; i++) ...[
                if (i != 0) const SizedBox(width: 5),
                Expanded(
                  child: AnimatedContainer(
                    duration: duration,
                    height: 4,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(4),
                      color: i <= step ? scheme.primary : scheme.outlineVariant,
                    ),
                  ),
                ),
              ],
            ]),
          ],
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 14),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (var i = 0; i < _steps.length; i++) ...[
            Expanded(
              child: _WizardStep(
                index: i,
                label: _steps[i],
                isActive: i == currentStep,
                isCompleted: i < currentStep,
              ),
            ),
            if (i < _steps.length - 1)
              Padding(
                padding: const EdgeInsets.only(top: 17),
                child: AnimatedContainer(
                  duration: duration,
                  width: 12,
                  height: 2,
                  color: i < currentStep
                      ? scheme.primary
                      : scheme.outlineVariant,
                ),
              ),
          ],
        ],
      ),
    );
  }
}

class _WizardStep extends StatelessWidget {
  final int index;
  final String label;
  final bool isActive;
  final bool isCompleted;

  const _WizardStep({
    required this.index,
    required this.label,
    required this.isActive,
    required this.isCompleted,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    final highlighted = isActive || isCompleted;

    return Column(
      children: [
        AnimatedContainer(
          duration: MediaQuery.disableAnimationsOf(context)
              ? Duration.zero : const Duration(milliseconds: 180),
          width: 36,
          height: 36,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: highlighted ? scheme.primary : scheme.surfaceContainerHigh,
          ),
          alignment: Alignment.center,
          child: isCompleted
              ? Icon(Icons.check_rounded, color: scheme.onPrimary, size: 20)
              : Text(
                  '${index + 1}',
                  style: TextStyle(
                    color: highlighted
                        ? scheme.onPrimary
                        : scheme.onSurfaceVariant,
                    fontWeight: FontWeight.w600,
                  ),
                ),
        ),
        const SizedBox(height: 8),
        Text(
          label,
          textAlign: TextAlign.center,
          style: theme.textTheme.labelSmall?.copyWith(
            color: highlighted ? scheme.primary : scheme.onSurfaceVariant,
            fontWeight: isActive ? FontWeight.w700 : FontWeight.w400,
          ),
        ),
      ],
    );
  }
}
