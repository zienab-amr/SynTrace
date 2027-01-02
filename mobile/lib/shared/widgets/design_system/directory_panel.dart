import 'package:material_ui/material_ui.dart';
import 'package:syntrace/core/theme/app_theme_extension.dart';

enum DirectoryKind {
  projects('Project directory', 'Projects, client assignments and delivery status.',
    ['Project', 'Client', 'Status', 'Jira mapping', 'Action'], [29, 18, 19, 21, 13]),
  clients('Client records', 'Contact details and current relationship status.',
    ['Client', 'Email', 'Phone', 'Status', 'Action'], [25, 26, 19, 17, 13]),
  team('Employee directory', 'Identity, contact information and access roles.',
    ['Employee', 'Email', 'Phone', 'Role', 'Action'], [26, 26, 19, 17, 12]);

  const DirectoryKind(this.title, this.subtitle, this.labels, this.sizes);
  final String title, subtitle;
  final List<String> labels;
  final List<int> sizes;
}

bool useTable(BuildContext context, double width) =>
    width >= 610 && MediaQuery.textScalerOf(context).scale(12) <= 14.5 &&
    MediaQuery.sizeOf(context).width > 760;

class DirectoryCells extends StatelessWidget {
  const DirectoryCells(this.kind, this.cells, {super.key});
  final DirectoryKind kind;
  final List<Widget> cells;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
    child: Row(children: [
      for (int i = 0; i < cells.length; i++)
        Expanded(
          flex: kind.sizes[i],
          child: Padding(
            padding: EdgeInsets.only(right: i == cells.length - 1 ? 0 : 7),
            child: Align(alignment: Alignment.centerLeft, child: cells[i]),
          ),
        ),
    ]),
  );
}

class DirectoryText extends StatelessWidget {
  const DirectoryText(this.value, {super.key});
  final String? value;

  @override
  Widget build(BuildContext context) {
    final label = value?.trim() ?? '';
    return Tooltip(
      message: label,
      child: Text(label.isEmpty ? '—' : label,
        maxLines: 2, overflow: TextOverflow.ellipsis,
        style: TextStyle(fontSize: 12, color: context.appColors.textSecondary)),
    );
  }
}

class DirectoryPanel extends StatelessWidget {
  const DirectoryPanel({super.key, required this.kind, required this.count,
    this.search, this.filters, this.cached = false});
  final DirectoryKind kind;
  final int? count;
  final Widget? search, filters;
  final bool cached;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final colors = context.appColors;
      final table = useTable(context, box.maxWidth);
      final content = <Widget>[
        ?search,
        ?filters,
      ];
      if (!table && content.isNotEmpty) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ?search,
            if (search != null && filters != null) const SizedBox(height: 6),
            ?filters,
            if (count != null) Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text('${kind.title}  ·  $count${cached ? " saved" : ""}',
                style: TextStyle(fontSize: 12, color: colors.textSecondary,
                  fontWeight: FontWeight.w600)),
            ),
          ],
        );
      }
      return DecoratedBox(
        decoration: BoxDecoration(
          color: colors.surface,
          borderRadius: BorderRadius.vertical(
            top: const Radius.circular(15),
            bottom: Radius.circular(table && (count ?? 0) > 0 ? 0 : 15),
          ),
          border: Border.all(color: colors.borderStrong),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Padding(
            padding: EdgeInsets.fromLTRB(14, table ? 15 : 12, 14, 12),
            child: Row(children: [
              Expanded(child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(kind.title, style: TextStyle(fontSize: 14,
                    color: colors.textPrimary, fontWeight: FontWeight.w700)),
                  if (table) ...[
                    const SizedBox(height: 4),
                    Text(kind.subtitle, style: TextStyle(
                      fontSize: 12, color: colors.textSecondary)),
                  ],
                ],
              )),
              if (count != null) ...[
                const SizedBox(width: 6),
                DecoratedBox(
                  decoration: BoxDecoration(
                    color: colors.surfaceMuted,
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(color: colors.border),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                    child: Text(cached ? '$count saved' : '$count shown',
                      style: TextStyle(fontSize: 11, color: colors.textSecondary,
                        fontWeight: FontWeight.w600)),
                  ),
                ),
              ],
            ]),
          ),
          if (content.isNotEmpty) ...[
            const Divider(height: 1),
            Padding(
              padding: const EdgeInsets.all(12),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  content.first,
                  if (content.length > 1) ...[
                    const SizedBox(height: 10), content.last,
                  ],
                ]),
            ),
          ],
          if (table && (count ?? 0) > 0) ...[
            const Divider(height: 1),
            DirectoryCells(kind, [
              for (final label in kind.labels)
                Text(label.toUpperCase(), style: TextStyle(
                  color: colors.textSecondary, fontSize: 10,
                  fontWeight: FontWeight.w800, letterSpacing: .7)),
            ]),
          ],
        ]),
      );
    },
  );
}

class DirectoryLine extends StatelessWidget {
  const DirectoryLine({super.key, required this.kind, required this.cells,
    required this.last, this.onTap});
  final DirectoryKind kind;
  final List<Widget> cells;
  final bool last;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    return Material(
      color: colors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(bottom: Radius.circular(last ? 14 : 0)),
        side: BorderSide(color: colors.border),
      ),
      child: InkWell(
        onTap: onTap,
        hoverColor: colors.infoSurface,
        child: DirectoryCells(kind, cells),
      ),
    );
  }
}
