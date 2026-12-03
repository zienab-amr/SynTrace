import 'package:flutter/material.dart';
import 'package:syntrace/shared/widgets/logo_mark.dart';

/// Startup presentation only. SplashScreen owns session navigation.
class SplashView extends StatelessWidget {
  const SplashView({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    return Scaffold(
      backgroundColor: theme.scaffoldBackgroundColor,
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final compact = constraints.maxHeight < 440;
            final brand = _SplashBrand(compact: compact);
            return Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.symmetric(
                  horizontal: 24,
                  vertical: 24,
                ),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 480),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (reduceMotion)
                        brand
                      else
                        TweenAnimationBuilder<double>(
                          tween: Tween(begin: 0.0, end: 1.0),
                          duration: const Duration(milliseconds: 450),
                          curve: Curves.easeOutCubic,
                          child: brand,
                          builder: (context, value, child) => Opacity(
                            opacity: value,
                            child: Transform.scale(
                              scale: 0.96 + 0.04 * value,
                              child: child,
                            ),
                          ),
                        ),
                      SizedBox(height: compact ? 22 : 36),
                      _SplashLoading(reduceMotion: reduceMotion),
                    ],
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

class _SplashBrand extends StatelessWidget {
  final bool compact;
  const _SplashBrand({required this.compact});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        ExcludeSemantics(child: LogoMark(size: compact ? 104 : 152)),
        SizedBox(height: compact ? 14 : 22),
        Semantics(
          header: true,
          child: Text(
            'SynTrace',
            textAlign: TextAlign.center,
            style: theme.textTheme.headlineLarge?.copyWith(
              fontSize: compact ? 34 : 44,
              height: 1.12,
              color: scheme.onSurface,
              fontWeight: FontWeight.w700,
              letterSpacing: -1.8,
            ),
          ),
        ),
        const SizedBox(height: 9),
        Text(
          'Never lose the why.',
          textAlign: TextAlign.center,
          style: theme.textTheme.bodyMedium?.copyWith(
            fontSize: 14,
            height: 1.4,
            color: scheme.onSurfaceVariant,
          ),
        ),
      ],
    );
  }
}

class _SplashLoading extends StatelessWidget {
  final bool reduceMotion;
  const _SplashLoading({required this.reduceMotion});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      label: 'Loading SynTrace',
      child: ExcludeSemantics(
        child: SizedBox(
          width: 28,
          height: 3,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(2),
            child: reduceMotion
                ? ColoredBox(color: scheme.primary)
                : LinearProgressIndicator(
                    minHeight: 3,
                    color: scheme.primary,
                    backgroundColor: scheme.primary.withValues(alpha: 0.16),
                  ),
          ),
        ),
      ),
    );
  }
}
