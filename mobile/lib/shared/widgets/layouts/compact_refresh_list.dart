import 'package:material_ui/material_ui.dart';

/// Refresh remains available for empty and short lists, not only overflowing ones.
class CompactRefreshList extends StatelessWidget {
  const CompactRefreshList({
    super.key,
    required this.onRefresh,
    required this.itemCount,
    required this.itemBuilder,
    required this.empty,
  });
  final Future<void> Function() onRefresh;
  final int itemCount;
  final IndexedWidgetBuilder itemBuilder;
  final Widget empty;
  @override
  Widget build(BuildContext context) => RefreshIndicator(
    onRefresh: onRefresh,
    child: ListView.builder(
      physics: const AlwaysScrollableScrollPhysics(),
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      itemCount: itemCount == 0 ? 1 : itemCount,
      itemBuilder: (context, index) => itemCount == 0
          ? Padding(
              padding: const EdgeInsets.symmetric(vertical: 28),
              child: Center(child: empty),
            )
          : itemBuilder(context, index),
    ),
  );
}
