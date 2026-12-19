import 'package:syntrace/shared/widgets/web_icon.dart';

import 'package:flutter/material.dart';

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
                'JARVIS',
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
                'Ask about your projects, tasks and meeting notes.',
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
                              child: WebIcon(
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
                            const WebIcon(Icons.arrow_forward, size: 15),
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

/// Reuse the web team's approved portrait, decoded at display resolution.
class _JarvisOrb extends StatelessWidget {
  const _JarvisOrb();
  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: Image.asset(
        'assets/icons/jarvis-approved.webp',
        width: 120,
        height: 120,
        fit: BoxFit.contain,
        cacheWidth: 240,
        semanticLabel: 'Jarvis',
      ),
    );
  }
}
