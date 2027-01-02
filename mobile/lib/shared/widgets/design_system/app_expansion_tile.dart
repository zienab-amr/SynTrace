import 'package:material_ui/material_ui.dart';

/// Provides a local Material surface for expansion tiles inside decorated
/// containers while preserving their appearance and expansion behavior.
class AppExpansionTile extends StatelessWidget {
  const AppExpansionTile({
    super.key,
    required this.title,
    this.subtitle,
    this.leading,
    this.tilePadding,
    this.childrenPadding,
    this.expandedCrossAxisAlignment,
    this.initiallyExpanded = false,
    this.shape,
    this.collapsedShape,
    this.children = const [],
  });

  final Widget title;
  final Widget? subtitle;
  final Widget? leading;
  final EdgeInsetsGeometry? tilePadding;
  final EdgeInsetsGeometry? childrenPadding;
  final CrossAxisAlignment? expandedCrossAxisAlignment;
  final bool initiallyExpanded;
  final ShapeBorder? shape;
  final ShapeBorder? collapsedShape;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Material(
      type: MaterialType.transparency,
      child: ExpansionTile(
        title: title,
        subtitle: subtitle,
        leading: leading,
        tilePadding: tilePadding,
        childrenPadding: childrenPadding,
        expandedCrossAxisAlignment: expandedCrossAxisAlignment,
        initiallyExpanded: initiallyExpanded,
        shape: shape,
        collapsedShape: collapsedShape,
        children: children,
      ),
    );
  }
}
