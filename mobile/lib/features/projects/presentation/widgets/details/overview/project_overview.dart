import 'package:material_ui/material_ui.dart';

import '../../../../data/models/project_api_model.dart';

import 'project_information_section.dart';
import 'project_unavailable_card.dart';
import 'project_overview_title.dart';

class ProjectOverview extends StatelessWidget {
  final ProjectApiModel project;
  final Widget githubIntegration;
  final Widget? teamSection;
  final VoidCallback? onChangeStatus;
  final Future<void> Function()? onRefresh;

  const ProjectOverview({
    super.key,
    required this.project,
    required this.githubIntegration,
    this.teamSection,
    this.onChangeStatus,
    this.onRefresh,
  });

  @override
  Widget build(BuildContext context) {
    final content = SingleChildScrollView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ProjectInformationSection(
            project: project,
            onChangeStatus: onChangeStatus,
          ),

          const SizedBox(height: 10),

          teamSection ??
              const ProjectUnavailableOverviewSection(
                title: 'Team members',
                icon: Icons.groups_outlined,
                message: 'Project member information is unavailable.',
              ),

          const SizedBox(height: 10),

          githubIntegration,
        ],
      ),
    );
    return onRefresh == null
        ? content
        : RefreshIndicator(onRefresh: onRefresh!, child: content);
  }
}

class ProjectUnavailableOverviewSection extends StatelessWidget {
  final String title;
  final IconData icon;
  final String message;

  const ProjectUnavailableOverviewSection({
    super.key,
    required this.title,
    required this.icon,
    required this.message,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ProjectOverviewTitle(title: title),
        const SizedBox(height: 8),
        ProjectUnavailableCard(icon: icon, message: message),
      ],
    );
  }
}
