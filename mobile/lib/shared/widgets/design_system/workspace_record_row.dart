import 'package:syntrace/shared/widgets/web_icon.dart';
import 'package:flutter/material.dart';
import 'package:syntrace/core/theme/app_theme_extension.dart';

/// Compact directory record, using workspace surfaces rather than auth gradients.
/// Content width (not device type) chooses between stacked and inline columns.
class WorkspaceRecordRow extends StatelessWidget {
  const WorkspaceRecordRow({
    super.key,
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.status,
    this.metadata,
    this.onTap,
  });

  final String title;
  final String subtitle;
  final IconData icon;
  final Widget status;
  final Widget? metadata;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = context.appColors;
    final scheme = theme.colorScheme;
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(10),
      side: BorderSide(color: colors.border),
    );
    return Material(
      color: colors.surface,
      shape: shape,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        customBorder: shape,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 10),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final wide =
                  constraints.maxWidth >= 620 &&
                  MediaQuery.textScalerOf(context).scale(14) <= 18;
              final identity = Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  if (subtitle.trim().isNotEmpty) ...[
                    const SizedBox(height: 3),
                    Text(
                      subtitle,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        fontSize: 11,
                        color: colors.textSecondary,
                      ),
                    ),
                  ],
                ],
              );
              final mark = Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: scheme.primary.withValues(alpha: .12),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: WebIcon(icon, color: scheme.primary, size: 18),
              );
              return Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  mark,
                  const SizedBox(width: 10),
                  if (wide) ...[
                    Expanded(flex: 3, child: identity),
                    const SizedBox(width: 12),
                    if (metadata != null) ...[
                      Expanded(flex: 2, child: metadata!),
                      const SizedBox(width: 12),
                    ],
                    Expanded(
                      flex: 2,
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: status,
                      ),
                    ),
                  ] else
                    Expanded(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          identity,
                          const SizedBox(height: 6),
                          Wrap(
                            spacing: 8,
                            runSpacing: 5,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [status, if (metadata != null) metadata!],
                          ),
                        ],
                      ),
                    ),
                  if (onTap != null) ...[
                    const SizedBox(width: 8),
                    Icon(
                      Icons.chevron_right_rounded,
                      color: scheme.primary,
                      size: 20,
                    ),
                  ],
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}
