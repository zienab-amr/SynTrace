import 'package:material_ui/material_ui.dart';

class SplashTitle extends StatelessWidget {
  const SplashTitle({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          'SynTrace',
          style: theme.textTheme.headlineMedium?.copyWith(
            fontWeight: FontWeight.w700,
            letterSpacing: -0.8,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          'Your work. Connected. Understood.',
          textAlign: TextAlign.center,
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 20),
        Semantics(
          label: 'Preparing your workspace',
          child: SizedBox(
            width: 76,
            child: MediaQuery.disableAnimationsOf(context)
                ? const LinearProgressIndicator(value: 1, minHeight: 2)
                : const LinearProgressIndicator(minHeight: 2),
          ),
        ),
      ],
    );
  }
}
