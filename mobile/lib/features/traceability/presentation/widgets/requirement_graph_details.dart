import 'package:material_ui/material_ui.dart';
import '../../data/requirement_graph_models.dart';
import 'requirement_graph_canvas.dart';

class RequirementGraphDetails extends StatelessWidget {
  const RequirementGraphDetails({
    super.key,
    required this.graph,
    required this.node,
  });
  final RequirementGraph graph;
  final RequirementGraphNode? node;
  @override
  Widget build(BuildContext context) {
    final selected = node;
    if (selected == null) return const Center(child: Text('Select a node'));
    final (color, icon) = graphStyle(selected.type);
    final relations = graph.edges.values.where(
      (e) => e.source == selected.id || e.target == selected.id,
    );
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Row(
          children: [
            Icon(icon, color: color),
            const SizedBox(width: 8),
            Expanded(child: Text(selected.type.replaceAll('_', ' '))),
          ],
        ),
        const SizedBox(height: 8),
        SelectableText(
          selected.label,
          style: Theme.of(context).textTheme.titleMedium,
        ),
        if (selected.type == 'test_execution')
          const Text('Manually reported evidence; not CI verified.'),
        if (selected.type == 'delivery_decision')
          const Text(
            'Historical reviewer decision; not current acceptance or deployment. Open Delivery Review for current evaluation.',
          ),
        const Divider(),
        for (final entry in selected.data.entries)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: SelectableText(
              '${entry.key}: ${entry.value ?? "Not available"}',
            ),
          ),
        const Divider(),
        Text(
          'Visible relationships',
          style: Theme.of(context).textTheme.titleSmall,
        ),
        for (final edge in relations)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('${edge.type} · ${edge.state}'),
                Text(
                  graph
                          .nodes[edge.source == selected.id
                              ? edge.target
                              : edge.source]
                          ?.label ??
                      'Unavailable node',
                ),
                if (edge.summaryOnly)
                  const Text(
                    'Summary only — not an additional confirmed link.',
                  ),
                if (edge.isHierarchy)
                  const Text('Jira hierarchy — not implementation evidence.'),
                if (edge.evidenceId != null)
                  SelectableText('Evidence: ${edge.evidenceId}'),
                if (edge.sourceVersion != null)
                  Text('Version: ${edge.sourceVersion}'),
                for (final entry in edge.data.entries)
                  SelectableText(
                    '${entry.key}: ${entry.value ?? "Not available"}',
                  ),
              ],
            ),
          ),
      ],
    );
  }
}
