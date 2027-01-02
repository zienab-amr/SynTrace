import 'package:material_ui/material_ui.dart';

/// Builds only the selected, authorized section. Changing the section disposes
/// its old content rather than retaining hidden, permission-scoped views.
class ProjectSectionSwitcher extends StatefulWidget {
  const ProjectSectionSwitcher({
    super.key,
    required this.sections,
    required this.emptyMessage,
  });

  final Map<String, WidgetBuilder> sections;
  final String emptyMessage;

  @override
  State<ProjectSectionSwitcher> createState() => _ProjectSectionSwitcherState();
}

class _ProjectSectionSwitcherState extends State<ProjectSectionSwitcher> {
  String? _selected;

  @override
  Widget build(BuildContext context) {
    if (widget.sections.isEmpty) {
      return Center(
        child: Text(widget.emptyMessage, textAlign: TextAlign.center),
      );
    }
    final selected = widget.sections.containsKey(_selected)
        ? _selected!
        : widget.sections.keys.first;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.sections.length > 1) ...[
          Wrap(
            spacing: 6,
            runSpacing: 4,
            children: [
              for (final name in widget.sections.keys)
                ChoiceChip(
                  label: Text(name),
                  selected: name == selected,
                  onSelected: (_) => setState(() => _selected = name),
                ),
            ],
          ),
          const SizedBox(height: 6),
        ],
        Expanded(
          child: KeyedSubtree(
            key: ValueKey(selected),
            child: Builder(builder: widget.sections[selected]!),
          ),
        ),
      ],
    );
  }
}
