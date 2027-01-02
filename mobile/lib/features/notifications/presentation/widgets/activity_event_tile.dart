import 'package:material_ui/material_ui.dart';
import '../../data/models/jira_event_model.dart';

class ActivityEventTile extends StatelessWidget {
  const ActivityEventTile({super.key, required this.event});
  final JiraEventModel event;
  @override
  Widget build(BuildContext context) {
    final github = event.source == 'github';
    final time = TimeOfDay.fromDateTime(
      event.timestamp.toLocal(),
    ).format(context);
    final theme = Theme.of(context);
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
      leading: CircleAvatar(
        backgroundColor: theme.colorScheme.secondaryContainer,
        child: Icon(
          github ? Icons.code : Icons.task_alt,
          color: theme.colorScheme.onSecondaryContainer,
        ),
      ),
      title: Text(event.label, style: theme.textTheme.titleSmall),
      subtitle: Text('${event.projectName} · $time'),
    );
  }
}
