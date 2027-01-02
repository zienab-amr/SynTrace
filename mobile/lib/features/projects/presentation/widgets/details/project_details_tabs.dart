import 'package:material_ui/material_ui.dart';

class ProjectDetailsTabs extends StatelessWidget {
  final TabController controller;

  const ProjectDetailsTabs({super.key, required this.controller});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    return Container(
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: colors.outlineVariant),
      ),
      child: TabBar(
        controller: controller,
        isScrollable: true,
        tabAlignment: TabAlignment.start,

        labelPadding: const EdgeInsets.symmetric(horizontal: 9),

        indicator: BoxDecoration(
          color: colors.primary.withValues(alpha: .12),
          borderRadius: BorderRadius.circular(7),
          border: Border.all(color: colors.primary.withValues(alpha: .24)),
        ),

        indicatorSize: TabBarIndicatorSize.tab,

        indicatorPadding: const EdgeInsets.all(3),

        dividerColor: Colors.transparent,

        labelColor: colors.primary,

        unselectedLabelColor: colors.onSurfaceVariant,

        labelStyle: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),

        unselectedLabelStyle: const TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w500,
        ),

        tabs: const [
          Tab(text: 'Overview', height: 44),
          Tab(text: 'GitHub', height: 44),
          Tab(text: 'Meeting notes', height: 44),
          Tab(text: 'Knowledge', height: 44),
        ],
      ),
    );
  }
}
