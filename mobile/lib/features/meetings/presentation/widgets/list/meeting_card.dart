import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:syntrace/shared/widgets/design_system/workspace_record_row.dart';
import '../../../data/models/knowledge_source_model.dart';
import '../meeting_status_badge.dart';

class MeetingCard extends StatelessWidget {
  const MeetingCard({
    super.key,
    required this.meeting,
    this.clientName,
    this.onTap,
  });
  final KnowledgeSourceSummary meeting;
  final String? clientName;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final details = [
      if (meeting.meetingMode != null)
        meeting.meetingMode == KnowledgeMeetingMode.online
            ? 'Online'
            : 'In person'
      else
        'Mode unspecified',
      meeting.meetingSourceType?.label ?? 'Source unspecified',
      if (meeting.meetingAt != null)
        DateFormat.yMMMd().add_jm().format(meeting.meetingAt!.toLocal()),
    ];
    return WorkspaceRecordRow(
      title: meeting.title,
      subtitle: [
        if (clientName != null) clientName!,
        'Version ${meeting.version}',
      ].join(' · '),
      icon: Icons.event_note_outlined,
      status: MeetingStatusBadge(status: meeting.status),
      metadata: Text(
        details.join(' · '),
        style: theme.textTheme.bodySmall?.copyWith(fontSize: 11),
      ),
      onTap: onTap,
    );
  }
}
