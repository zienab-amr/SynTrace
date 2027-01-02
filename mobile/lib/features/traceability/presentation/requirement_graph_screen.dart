import 'package:syntrace/shared/widgets/layouts/app_page_scaffold.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:syntrace/core/permissions/permission_detail_boundary.dart';
import 'package:syntrace/core/permissions/permission_runtime.dart';
import 'cubit/requirement_graph_cubit.dart';
import 'cubit/requirement_graph_state.dart';
import 'widgets/requirement_graph_canvas.dart';
import 'widgets/requirement_graph_details.dart';
import 'widgets/requirement_graph_sections.dart';
import 'delivery_review_screen.dart';

class RequirementGraphScreen extends StatefulWidget {
  const RequirementGraphScreen({
    super.key,
    required this.projectId,
    required this.requirementId,
  });
  final String projectId, requirementId;
  @override
  State<RequirementGraphScreen> createState() => _RequirementGraphScreenState();
}

class _RequirementGraphScreenState extends State<RequirementGraphScreen> {
  late final _access = PermissionRuntime.instance.cubit.state;
  @override
  Widget build(BuildContext context) => WorkspaceDetailScaffold(
    maxWidth: 1440,
    appBar: AppBar(title: const Text('Traceability graph')),
    body: PermissionDetailBoundary(
      access: _access,
      child: BlocProvider(
        key: ValueKey((widget.projectId, widget.requirementId)),
        create: (_) => RequirementGraphCubit(
          projectId: widget.projectId,
          requirementId: widget.requirementId,
        )..load(),
        child: BlocBuilder<RequirementGraphCubit, RequirementGraphState>(
          builder: (context, state) {
            final cubit = context.read<RequirementGraphCubit>();
            final graph = state.graph;
            if (graph == null) {
              if (state.busy ||
                  state.status == RequirementGraphStatus.initial) {
                return const Center(child: CircularProgressIndicator());
              }
              return Center(
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        state.message ?? 'Graph unavailable',
                        textAlign: TextAlign.center,
                      ),
                      if (state.status != RequirementGraphStatus.restricted)
                        TextButton(
                          onPressed: cubit.load,
                          child: const Text('Retry'),
                        ),
                    ],
                  ),
                ),
              );
            }
            final canvas = RequirementGraphCanvas(
              key: ValueKey(graph.graphRevision),
              graph: graph,
              selected: state.selectedNodeId,
              onSelect: cubit.selectNode,
            );
            final details = RequirementGraphDetails(
              graph: graph,
              node: state.selectedNode,
            );
            return Column(
              children: [
                Padding(
                  padding: const EdgeInsets.all(12),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          '${graph.nodes.length} visible nodes · ${graph.edges.length} visible relationships\nRevision ${graph.sourceVersion}',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ),
                      IconButton(
                        tooltip: 'Current delivery evaluation',
                        icon: const Icon(Icons.assignment_outlined),
                        onPressed: state.busy
                            ? null
                            : () => Navigator.of(context).push<void>(
                                MaterialPageRoute<void>(
                                  builder: (_) => DeliveryReviewScreen(
                                    projectId: widget.projectId,
                                    requirementId: widget.requirementId,
                                  ),
                                ),
                              ),
                      ),
                      IconButton(
                        tooltip: 'Reload graph',
                        onPressed: state.busy ? null : cubit.load,
                        icon: const Icon(Icons.refresh),
                      ),
                    ],
                  ),
                ),
                RequirementGraphSections(state: state, cubit: cubit),
                const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                  child: Wrap(
                    spacing: 12,
                    runSpacing: 4,
                    children: [
                      Text('Teal: confirmed'),
                      Text('Orange dashed: needs review'),
                      Text('Dotted: hierarchy / summary'),
                      Text('Grey: other relationships'),
                    ],
                  ),
                ),
                if (state.busy) const LinearProgressIndicator(),
                Expanded(
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      if (constraints.maxWidth >= 850) {
                        return Row(
                          children: [
                            Expanded(child: canvas),
                            const VerticalDivider(width: 1),
                            SizedBox(width: 320, child: details),
                          ],
                        );
                      }
                      return Column(
                        children: [
                          Expanded(flex: 3, child: canvas),
                          const Divider(height: 1),
                          Expanded(flex: 2, child: details),
                        ],
                      );
                    },
                  ),
                ),
              ],
            );
          },
        ),
      ),
    ),
  );
}
