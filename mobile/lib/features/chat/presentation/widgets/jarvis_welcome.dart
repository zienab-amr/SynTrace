import 'package:syntrace/shared/widgets/design_system/workspace_motion.dart';
import 'package:syntrace/shared/widgets/web_icon.dart';

import 'package:material_ui/material_ui.dart';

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
          constraints: const BoxConstraints(maxWidth: 880),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const WorkspaceArrival(
                child: Center(child: _JarvisOrb()),
              ),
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
                  fontSize: MediaQuery.sizeOf(context).width < 580 ? 25 : 32,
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
              LayoutBuilder(
                builder: (context, box) {
                  final wide = box.maxWidth >= 720 &&
                      MediaQuery.textScalerOf(context).scale(14) <= 18;
                  final width = wide ? (box.maxWidth - 24) / 3 : box.maxWidth;
                  return Wrap(
                    spacing: 12,
                    runSpacing: 9,
                    children: [
                      for (final (index, prompt) in prompts.indexed)
                        SizedBox(
                          width: width,
                          child: WorkspaceArrival(
                            index: index + 1,
                            child: WorkspaceHover(
                              lift: true,
                              child: _prompt(context, prompt, wide),
                            ),
                          ),
                        ),
                    ],
                  );
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _prompt(
    BuildContext context,
    (IconData, String, String) prompt,
    bool wide,
  ) {
    final colors = Theme.of(context).colorScheme;
    final radius = BorderRadius.circular(14);
    final badge = Container(
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: colors.primary.withValues(alpha: .09),
        borderRadius: BorderRadius.circular(9),
      ),
      child: WebIcon(prompt.$1, color: colors.primary, size: 18),
    );
    final arrow = WebIcon(Icons.arrow_forward, color: colors.primary, size: 16);
    final copy = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(prompt.$2, style: const TextStyle(
          fontSize: 14, height: 1.4, fontWeight: FontWeight.w700,
        )),
        const SizedBox(height: 5),
        Text(prompt.$3, style: TextStyle(
          color: colors.onSurfaceVariant, fontSize: 12.5, height: 1.45,
        )),
      ],
    );
    return Material(
      color: colors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: radius,
        side: BorderSide(color: colors.outlineVariant),
      ),
      child: InkWell(
        onTap: onPrompt == null ? null : () => onPrompt!(prompt.$3),
        borderRadius: radius,
        child: Padding(
          padding: EdgeInsets.all(wide ? 16 : 12),
          child: wide
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(children: [badge, const Spacer(), arrow]),
                    const SizedBox(height: 14),
                    copy,
                  ],
                )
              : Row(children: [
                  badge,
                  const SizedBox(width: 10),
                  Expanded(child: copy),
                  const SizedBox(width: 6),
                  arrow,
                ]),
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
      child: DecoratedBox(
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          gradient: RadialGradient(colors: [
            Theme.of(context).colorScheme.primary.withValues(alpha: .16),
            Colors.transparent,
          ]),
        ),
        child: Image.asset(
          'assets/icons/jarvis-approved.webp',
          width: 116,
          height: 116,
          fit: BoxFit.contain,
          cacheWidth: 232,
          semanticLabel: 'Jarvis',
          errorBuilder: (_, _, _) => const SizedBox.square(
            dimension: 78,
            child: Icon(Icons.hub_outlined, size: 44),
          ),
        ),
      ),
    );
  }
}
