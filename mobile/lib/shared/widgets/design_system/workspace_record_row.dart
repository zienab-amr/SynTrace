import 'directory_panel.dart';
import 'package:syntrace/shared/widgets/web_icon.dart';
import 'package:material_ui/material_ui.dart';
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
    this.directory,
    this.contact,
    this.last = false,
    this.onTap,
  });

  final DirectoryKind? directory;
  final String? contact;
  final bool last;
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
    final kind = directory;
    if (kind != null) {
      return LayoutBuilder(builder: (context, box) {
        if (!useTable(context, box.maxWidth)) {
          return Padding(
            padding: const EdgeInsets.only(top: 8),
            child: WorkspaceRecordRow(title: title, subtitle: subtitle,
              icon: icon, metadata: metadata, status: status, onTap: onTap),
          );
        }
        final details = kind == DirectoryKind.clients;
        return DirectoryLine(kind: kind, last: last, onTap: onTap, cells: [
          Row(children: [
            Container(
              width: 32, height: 32, alignment: Alignment.center,
              decoration: BoxDecoration(color: colors.infoSurface,
                borderRadius: BorderRadius.circular(9)),
              child: Text(title.trim().isEmpty ? '·' : title.trim().characters.first.toUpperCase(),
                style: TextStyle(color: scheme.primary, fontWeight: FontWeight.w800)),
            ),
            const SizedBox(width: 9),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, maxLines: 2, overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
                if (!details && subtitle.isNotEmpty) DirectoryText(subtitle),
              ])),
          ]),
          DirectoryText(contact),
          if (details) metadata ?? const DirectoryText(null) else status,
          if (details) status else metadata ?? const DirectoryText(null),
          if (onTap != null)
            OutlinedButton(
              style: OutlinedButton.styleFrom(
                minimumSize: const Size(0, 32),
                padding: const EdgeInsets.symmetric(horizontal: 9),
                foregroundColor: scheme.primary,
                textStyle: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
              ),
              onPressed: onTap,
              child: const Text('View'),
            )
          else const SizedBox.shrink(),
        ]);
      });
    }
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
                            children: [status, ?metadata],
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
