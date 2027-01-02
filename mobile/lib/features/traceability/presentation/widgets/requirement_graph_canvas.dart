import 'dart:math' as math;
import 'package:material_ui/material_ui.dart';
import '../../data/requirement_graph_models.dart';

(Color, IconData) graphStyle(String type) => switch (type) {
  'requirement' => (Colors.indigo, Icons.account_tree_outlined),
  'requirement_version' => (Colors.blueGrey, Icons.history),
  'jira_issue' => (Colors.blue, Icons.task_alt),
  'jira_bug' => (Colors.red, Icons.bug_report_outlined),
  'github_commit' => (Colors.teal, Icons.commit),
  'github_pull_request' => (Colors.teal, Icons.merge_type),
  'github_file' => (Colors.teal, Icons.code),
  'test_case' => (Colors.green, Icons.fact_check_outlined),
  'test_execution' => (Colors.green, Icons.play_circle_outline),
  'delivery_decision' => (
    Colors.deepOrange,
    Icons.assignment_turned_in_outlined,
  ),
  _ => (Colors.grey, Icons.circle_outlined),
};

class RequirementGraphCanvas extends StatefulWidget {
  const RequirementGraphCanvas({
    super.key,
    required this.graph,
    required this.selected,
    required this.onSelect,
  });
  final RequirementGraph graph;
  final String? selected;
  final ValueChanged<String> onSelect;
  @override
  State<RequirementGraphCanvas> createState() => _RequirementGraphCanvasState();
}

class _RequirementGraphCanvasState extends State<RequirementGraphCanvas> {
  final _transform = TransformationController();
  final _positions = <String, Offset>{};
  static const double stepX = 224, stepY = 112;
  @override
  void dispose() {
    _transform.dispose();
    super.dispose();
  }

  void _layout() {
    _positions.clear();
    final graph = widget.graph;
    _positions[graph.rootId] = const Offset(112, 70);
    final groups = <String, List<RequirementGraphNode>>{};
    for (final node in graph.nodes.values) {
      if (node.id != graph.rootId) {
        groups.putIfAbsent(node.type, () => []).add(node);
      }
    }
    var column = 0;
    for (final type in groups.keys.toList()..sort()) {
      final nodes = groups[type]!;
      for (var i = 0; i < nodes.length; i++) {
        _positions[nodes[i].id] = Offset(112 + column * stepX, 190 + i * stepY);
      }
      column++;
    }
  }

  void _zoom(double factor) {
    final current = _transform.value;
    final scale = current.getMaxScaleOnAxis();
    final next = (scale * factor).clamp(.25, 3.0).toDouble();
    final matrix = current.clone();
    matrix.setEntry(0, 0, next);
    matrix.setEntry(1, 1, next);
    _transform.value = matrix;
  }

  @override
  Widget build(BuildContext context) {
    _layout();
    final width = _positions.values.fold<double>(
      320,
      (v, p) => math.max(v, p.dx + 112),
    );
    final height = _positions.values.fold<double>(
      320,
      (v, p) => math.max(v, p.dy + 70),
    );
    final colors = Theme.of(context).colorScheme;
    return LayoutBuilder(
      builder: (context, constraints) => Stack(
        children: [
          Positioned.fill(
            child: InteractiveViewer(
              transformationController: _transform,
              constrained: false,
              minScale: .25,
              maxScale: 3,
              boundaryMargin: const EdgeInsets.all(120),
              child: SizedBox(
                width: math.max(width, constraints.maxWidth),
                height: math.max(height, constraints.maxHeight),
                child: Stack(
                  children: [
                    Positioned.fill(
                      child: CustomPaint(
                        painter: _Edges(
                          widget.graph,
                          Map.of(_positions),
                          colors.outline,
                        ),
                      ),
                    ),
                    for (final node in widget.graph.nodes.values)
                      Positioned(
                        left: _positions[node.id]!.dx - 96,
                        top: _positions[node.id]!.dy - 38,
                        width: 192,
                        height: 76,
                        child: _NodeCard(
                          node: node,
                          selected: widget.selected == node.id,
                          onTap: () => widget.onSelect(node.id),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
          Positioned(
            right: 12,
            bottom: 12,
            child: Material(
              elevation: 3,
              borderRadius: BorderRadius.circular(14),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    tooltip: 'Zoom in',
                    onPressed: () => _zoom(1.25),
                    icon: const Icon(Icons.add),
                  ),
                  IconButton(
                    tooltip: 'Zoom out',
                    onPressed: () => _zoom(.8),
                    icon: const Icon(Icons.remove),
                  ),
                  IconButton(
                    tooltip: 'Reset view',
                    onPressed: () => _transform.value = Matrix4.identity(),
                    icon: const Icon(Icons.center_focus_strong),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _NodeCard extends StatelessWidget {
  const _NodeCard({
    required this.node,
    required this.selected,
    required this.onTap,
  });
  final RequirementGraphNode node;
  final bool selected;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final (color, icon) = graphStyle(node.type);
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      button: true,
      selected: selected,
      label: '${node.type}: ${node.label}',
      child: Material(
        color: selected ? scheme.primaryContainer : scheme.surface,
        elevation: selected ? 4 : 1,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(
            color: selected ? scheme.primary : color,
            width: selected ? 2 : 1,
          ),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(9),
            child: Row(
              children: [
                Icon(icon, color: color, size: 22),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        node.type.replaceAll('_', ' '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.labelSmall,
                      ),
                      Text(
                        node.label,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Edges extends CustomPainter {
  _Edges(this.graph, this.positions, this.neutral);
  final RequirementGraph graph;
  final Map<String, Offset> positions;
  final Color neutral;
  @override
  void paint(Canvas canvas, Size size) {
    for (final edge in graph.edges.values) {
      final a = positions[edge.source], b = positions[edge.target];
      if (a == null || b == null) continue;
      final color = edge.summaryOnly || edge.isHierarchy
          ? neutral
          : edge.needsReview
          ? Colors.orange
          : edge.confirmed
          ? Colors.teal
          : neutral;
      final paint = Paint()
        ..color = color
        ..strokeWidth = edge.confirmed ? 2 : 1.4;
      final delta = b - a;
      final length = delta.distance;
      if (length == 0) continue;
      if (edge.summaryOnly || edge.isHierarchy || edge.needsReview) {
        final unit = delta / length;
        final dash = edge.summaryOnly || edge.isHierarchy ? 3.0 : 8.0;
        for (double d = 0; d < length; d += dash + 5) {
          canvas.drawLine(
            a + unit * d,
            a + unit * math.min(d + dash, length),
            paint,
          );
        }
      } else {
        canvas.drawLine(a, b, paint);
      }
    }
  }

  @override
  bool shouldRepaint(covariant _Edges oldDelegate) => true;
}
