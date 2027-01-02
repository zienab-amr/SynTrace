import 'package:material_ui/material_ui.dart';

/// Static placeholders avoid perpetual shimmer, layout jumps and inaccessible fake data.
class WorkspaceLoadingPlaceholder extends StatelessWidget {
  const WorkspaceLoadingPlaceholder({super.key});
  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Semantics(
      label: 'Loading workspace',
      liveRegion: true,
      child: ExcludeSemantics(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final columns = constraints.maxWidth >= 730
                ? 4
                : constraints.maxWidth >= 270
                ? 2
                : 1;
            final width = (constraints.maxWidth - 8 * (columns - 1)) / columns;
            Widget line(double height, double width) => Container(
              height: height,
              width: width,
              decoration: BoxDecoration(
                color: colors.onSurface.withValues(alpha: .08),
                borderRadius: BorderRadius.circular(5),
              ),
            );
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (var i = 0; i < 4; i++)
                      Container(
                        width: width,
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: colors.surface,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: colors.outlineVariant),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            line(28, 28),
                            const SizedBox(height: 8),
                            line(8, 85),
                            const SizedBox(height: 8),
                            line(22, 44),
                            const SizedBox(height: 6),
                            line(7, 100),
                          ],
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: colors.surface,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: colors.outlineVariant),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      line(12, 120),
                      const SizedBox(height: 14),
                      for (var i = 0; i < 4; i++) ...[
                        line(8, constraints.maxWidth * (.35 + .12 * i)),
                        const SizedBox(height: 12),
                      ],
                    ],
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}
