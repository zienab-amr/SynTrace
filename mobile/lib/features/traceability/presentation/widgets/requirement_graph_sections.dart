import 'package:material_ui/material_ui.dart';
import '../cubit/requirement_graph_cubit.dart';
import '../cubit/requirement_graph_state.dart';

class RequirementGraphSections extends StatelessWidget {
  const RequirementGraphSections({
    super.key,
    required this.state,
    required this.cubit,
  });
  final RequirementGraphState state;
  final RequirementGraphCubit cubit;
  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    scrollDirection: Axis.horizontal,
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
    child: Row(
      children: [
        for (final section in state.graph!.sections.values)
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: ActionChip(
              avatar: Icon(
                section.restricted ? Icons.lock_outline : Icons.layers_outlined,
                size: 18,
              ),
              label: Text(
                '${section.section}: ${section.state}'
                '${section.total == null ? "" : " · ${section.total}"}'
                '${section.limited ? " · limited" : ""}'
                '${section.canLoadMore ? " · load more" : ""}',
              ),
              onPressed: state.busy
                  ? null
                  : section.canLoadMore
                  ? () => cubit.loadMore(section.section)
                  : section.section == 'hierarchy' &&
                        !section.restricted &&
                        section.limited &&
                        (state.depth < 5 || state.hierarchyLimit < 50)
                  ? cubit.expandHierarchy
                  : null,
            ),
          ),
      ],
    ),
  );
}
