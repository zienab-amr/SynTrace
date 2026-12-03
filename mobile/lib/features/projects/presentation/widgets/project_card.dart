import 'package:flutter/material.dart';

import 'package:syntrace/shared/widgets/design_system/design_system.dart';
import 'package:syntrace/shared/widgets/design_system/workspace_record_row.dart';

import '../../data/models/project_api_model.dart';

class ProjectCard extends StatelessWidget {
  final ProjectApiModel project;
  final VoidCallback? onTap;

  const ProjectCard({super.key, required this.project, this.onTap});

  @override
  Widget build(BuildContext context) {
    final description = project.description?.trim() ?? '';
    return WorkspaceRecordRow(
      title: project.name,
      subtitle: description.isEmpty ? 'No description provided.' : description,
      icon: Icons.folder_outlined,
      status: _ProjectStatusBadge(status: project.status),
      metadata: _ProjectIntegration(isLinked: project.hasJiraProject),
      onTap: onTap,
    );
  }
}

class _ProjectStatusBadge extends StatelessWidget {
  final ProjectApiStatus? status;

  const _ProjectStatusBadge({required this.status});

  @override
  Widget build(BuildContext context) {
    final tone = switch (status) {
      ProjectApiStatus.inProgress => AppStatusTone.info,
      ProjectApiStatus.completed => AppStatusTone.success,
      ProjectApiStatus.onHold => AppStatusTone.warning,
      ProjectApiStatus.cancelled => AppStatusTone.error,
      _ => AppStatusTone.neutral,
    };

    return AppStatusBadge(
      label: status?.label ?? 'Status unavailable',
      tone: tone,
      showDot: false,
    );
  }
}

class _ProjectIntegration extends StatelessWidget {
  final bool isLinked;

  const _ProjectIntegration({required this.isLinked});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(
          isLinked ? Icons.link_rounded : Icons.link_off_rounded,
          size: 15,
          color: isLinked ? scheme.primary : scheme.onSurfaceVariant,
        ),
        const SizedBox(width: 7),
        Flexible(
          child: Text(
            isLinked ? 'Jira linked' : 'Jira not linked',
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.labelMedium?.copyWith(
              fontSize: 11,
              color: isLinked ? scheme.primary : scheme.onSurfaceVariant,
            ),
          ),
        ),
      ],
    );
  }
}
