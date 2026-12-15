import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:syntrace/shared/widgets/logo_mark.dart';

class JarvisWelcome extends StatelessWidget {
  final ValueChanged<String>? onPrompt;
  const JarvisWelcome({super.key, this.onPrompt});
  static const prompts = [
    (
      Icons.layers_outlined,
      'Understand project progress',
      'Summarize the current progress across my accessible projects and cite the records you use.',
    ),
    (
      Icons.warning_amber_rounded,
      'Investigate a blocker',
      'Which current project issues or dependencies need attention? Explain the supporting context.',
    ),
    (
      Icons.description_outlined,
      'Find a decision',
      'What decisions and action items are available in the meeting notes I can access?',
    ),
  ];
  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Center(child: _JarvisOrb()),
              const SizedBox(height: 12),
              Text(
                'JARVIS 5.1 / WORKSPACE ASSISTANT',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 10,
                  letterSpacing: 1.5,
                  color: colors.primary,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 8),
              Text.rich(
                TextSpan(
                  text: 'See the context\n',
                  children: [
                    TextSpan(
                      text: 'behind the work.',
                      style: TextStyle(color: colors.secondary),
                    ),
                  ],
                ),
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 27,
                  height: 1.18,
                  letterSpacing: -.7,
                  color: colors.onSurface,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 10),
              Text(
                'Ask about the projects and knowledge records you are authorized to access. Answers use your company-scoped workspace.',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 14,
                  height: 1.5,
                  color: colors.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 20),
              Text(
                'Start with a question',
                style: Theme.of(context).textTheme.titleSmall,
              ),
              const SizedBox(height: 8),
              for (final prompt in prompts)
                Padding(
                  padding: const EdgeInsets.only(bottom: 7),
                  child: Material(
                    color: colors.surface,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(16),
                      side: BorderSide(color: colors.outlineVariant),
                    ),
                    child: InkWell(
                      onTap: onPrompt == null
                          ? null
                          : () => onPrompt!(prompt.$3),
                      borderRadius: BorderRadius.circular(16),
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Row(
                          children: [
                            Container(
                              width: 32,
                              height: 32,
                              decoration: BoxDecoration(
                                color: colors.primary.withValues(alpha: .10),
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Icon(
                                prompt.$1,
                                color: colors.primary,
                                size: 17,
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    prompt.$2,
                                    style: const TextStyle(
                                      fontSize: 14,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  const SizedBox(height: 3),
                                  Text(
                                    prompt.$3,
                                    style: TextStyle(
                                      fontSize: 12,
                                      height: 1.3,
                                      color: colors.onSurfaceVariant,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const Icon(Icons.arrow_forward, size: 15),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Web-inspired radial highlight, floating mark and phase-offset ripple rings.
/// The original logo is retained; no raster animation or network dependency.
class _JarvisOrb extends StatefulWidget {
  const _JarvisOrb();
  @override
  State<_JarvisOrb> createState() => _JarvisOrbState();
}

class _JarvisOrbState extends State<_JarvisOrb>
    with SingleTickerProviderStateMixin {
  late final AnimationController _motion = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 7),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context) || !TickerMode.of(context)) {
      _motion.stop();
      _motion.value = 0;
    } else if (!_motion.isAnimating) {
      _motion.repeat();
    }
  }

  @override
  void dispose() {
    _motion.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final reduced = MediaQuery.disableAnimationsOf(context);
    return RepaintBoundary(
      child: SizedBox(
        width: 110,
        height: 110,
        child: AnimatedBuilder(
          animation: _motion,
          child: Container(
            width: 78,
            height: 78,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: RadialGradient(
                center: const Alignment(-.35, -.45),
                colors: [colors.primary.withValues(alpha: .38), colors.surface],
              ),
              border: Border.all(color: colors.primary.withValues(alpha: .4)),
              boxShadow: [
                BoxShadow(
                  color: colors.primary.withValues(alpha: .12),
                  blurRadius: 20,
                ),
              ],
            ),
            child: const Center(child: LogoMark(size: 42)),
          ),
          builder: (context, child) {
            final t = _motion.value;
            return Stack(
              alignment: Alignment.center,
              children: [
                if (!reduced)
                  for (var i = 0; i < 2; i++)
                    _ring(colors, (t * 2 + i * .5) % 1, i),
                Transform.translate(
                  offset: Offset(0, reduced ? 0 : 3 * _wave(t)),
                  child: child,
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  double _wave(double t) => math.sin(t * 2 * math.pi);

  Widget _ring(ColorScheme colors, double phase, int i) => Container(
    width: 80 + 28 * phase,
    height: 80 + 28 * phase,
    decoration: BoxDecoration(
      shape: BoxShape.circle,
      border: Border.all(
        color: (i == 0 ? colors.primary : colors.secondary).withValues(
          alpha: .30 * (1 - phase),
        ),
      ),
    ),
  );
}
