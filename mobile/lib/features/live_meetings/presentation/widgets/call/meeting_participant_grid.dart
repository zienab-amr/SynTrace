import 'package:material_ui/material_ui.dart';

class MeetingParticipantGrid extends StatelessWidget {
  const MeetingParticipantGrid({
    super.key,
    required this.itemCount,
    required this.itemBuilder,
    this.focusedIndex,
  });

  final int itemCount;
  final IndexedWidgetBuilder itemBuilder;
  final int? focusedIndex;

  @override
  Widget build(BuildContext context) {
    if (itemCount == 0) {
      return const SizedBox.shrink();
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        if (itemCount == 1 && constraints.hasBoundedHeight) {
          return Padding(
            padding: const EdgeInsets.all(12),
            child: SizedBox.expand(child: itemBuilder(context, 0)),
          );
        }
        final focus = focusedIndex;
        if (focus != null &&
            focus >= 0 &&
            focus < itemCount &&
            itemCount > 1 &&
            constraints.maxHeight >= 260) {
          final wide = constraints.maxWidth >= 760 ||
              (constraints.maxWidth >= 560 && constraints.maxHeight < 400);
          final strip = ListView.separated(
            scrollDirection: wide ? Axis.vertical : Axis.horizontal,
            itemCount: itemCount - 1,
            separatorBuilder: (_, _) =>
                SizedBox(width: wide ? 0 : 8, height: wide ? 8 : 0),
            itemBuilder: (context, index) => SizedBox(
              width: wide ? null : 156,
              height: wide ? 130 : null,
              child: itemBuilder(context, index < focus ? index : index + 1),
            ),
          );
          final stage = itemBuilder(context, focus);
          return Padding(
            padding: const EdgeInsets.all(12),
            child: wide
                ? Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(child: stage),
                      const SizedBox(width: 10),
                      SizedBox(width: 200, child: strip),
                    ],
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(child: stage),
                      const SizedBox(height: 10),
                      SizedBox(height: 112, child: strip),
                    ],
                  ),
          );
        }
        final compact = constraints.maxWidth < 500;
        final padding = compact ? 8.0 : 12.0;
        final gap = compact ? 6.0 : 10.0;

        final width = constraints.maxWidth;
        final height = constraints.maxHeight;

        final columns = switch (itemCount) {
          1 => 1,
          2 => width >= 720 || (width >= 460 && height < 350) ? 2 : 1,
          _ =>
            width >= 1100
                ? 4
                : width >= 760
                ? 3
                : 2,
        };

        final rows = (itemCount / columns).ceil();

        final tileWidth = (width - padding * 2 - gap * (columns - 1)) / columns;

        final availableHeight =
            (height - padding * 2 - gap * (rows - 1)) / rows;

        final tileHeight = itemCount == 1
            ? availableHeight.clamp(160.0, 720.0)
            : availableHeight.clamp(columns == 1 ? 150.0 : 120.0, 420.0);

        return GridView.builder(
          padding: EdgeInsets.all(padding),
          itemCount: itemCount,
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: columns,
            crossAxisSpacing: gap,
            mainAxisSpacing: gap,
            childAspectRatio:
                tileWidth.clamp(1.0, double.infinity) / tileHeight,
          ),
          itemBuilder: itemBuilder,
        );
      },
    );
  }
}
