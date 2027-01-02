import 'package:material_ui/material_ui.dart';

typedef MeetingAccess = ({Set<String> available, Set<String> granted});

class MeetingAccessDialog extends StatefulWidget {
  const MeetingAccessDialog({
    super.key,
    required this.roleName,
    required this.load,
    required this.save,
  });
  final String roleName;
  final Future<MeetingAccess> Function() load;
  final Future<String?> Function(Set<String>) save;

  @override
  State<MeetingAccessDialog> createState() => _MeetingAccessDialogState();
}

class _MeetingAccessDialogState extends State<MeetingAccessDialog> {
  static const labels = {
    'Meetings.Create': 'Create meetings',
    'Meetings.ReadPending': 'Read pending meetings',
    'Meetings.ReadApproved': 'Read approved meetings',
    'Meetings.UseAgent': 'Use the meeting assistant',
    'Meetings.ManageLiveSessions': 'Manage live meetings',
    'Meetings.Approve': 'Approve meeting items',
    'Meetings.Edit': 'Edit meeting content',
    'Meetings.ExportPdf': 'Export requirements PDF',
    'Meetings.PublishJiraTasks': 'Publish drafts to Jira',
    'Meetings.Delete': 'Delete meetings',
  };
  static const descriptions = {
    'Meetings.Create': 'Create a new meeting or meeting record.',
    'Meetings.ReadPending':
        'View meeting content awaiting review, within allowed scope.',
    'Meetings.ReadApproved': 'View approved meeting notes and outcomes.',
    'Meetings.UseAgent': 'Ask the meeting assistant for help and analysis.',
    'Meetings.ManageLiveSessions': 'Start and manage live meeting assistance.',
    'Meetings.Approve': 'Review and approve extracted meeting items.',
    'Meetings.Edit':
        'Update meeting content and retry extraction where allowed.',
    'Meetings.ExportPdf': 'Export meeting requirements as a PDF.',
    'Meetings.PublishJiraTasks': 'Publish approved meeting drafts to Jira.',
    'Meetings.Delete': 'Delete or withdraw meeting records where permitted.',
  };
  static const groups = <String, List<String>>{
    'Read & capture': [
      'Meetings.ReadApproved',
      'Meetings.ReadPending',
      'Meetings.Create',
    ],
    'AI & live sessions': ['Meetings.UseAgent', 'Meetings.ManageLiveSessions'],
    'Review & delivery': [
      'Meetings.Edit',
      'Meetings.Approve',
      'Meetings.ExportPdf',
      'Meetings.PublishJiraTasks',
    ],
    'Sensitive actions': ['Meetings.Delete'],
  };
  MeetingAccess? access;
  Set<String> selected = {};
  bool busy = true;
  String? error;

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final result = await widget.load();
      if (!mounted) return;
      setState(() {
        access = result;
        selected = {...result.granted};
      });
    } catch (_) {
      if (mounted) {
        setState(() => error = 'Could not load meeting permissions.');
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> save() async {
    setState(() {
      busy = true;
      error = null;
    });
    String? failure;
    try {
      failure = await widget.save({...selected});
    } catch (_) {
      failure =
          'Could not confirm the change. Reopen this role to check its access.';
    }
    if (!mounted) return;
    if (failure == null) {
      Navigator.pop(context);
    } else {
      setState(() {
        busy = false;
        error = failure;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final available = access?.available ?? <String>{};
    final changed =
        access != null &&
        (selected.length != access!.granted.length ||
            !selected.containsAll(access!.granted));
    final theme = Theme.of(context);
    final other =
        available
            .where((key) => !groups.values.any((keys) => keys.contains(key)))
            .toList()
          ..sort();
    final sections = {
      ...groups,
      if (other.isNotEmpty) 'Other available access': other,
    };
    return AlertDialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      titlePadding: const EdgeInsets.fromLTRB(20, 20, 20, 8),
      contentPadding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
      title: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Role permissions', style: theme.textTheme.titleLarge),
          const SizedBox(height: 4),
          Text(
            widget.roleName,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
      content: SizedBox(
        width: 480,
        height: MediaQuery.sizeOf(context).height * .56,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Meeting access', style: theme.textTheme.titleSmall),
            const SizedBox(height: 4),
            Text(
              '${selected.intersection(available).length} of ${available.length} enabled. Changes apply to members of this role.',
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: 8),
            if (busy) const LinearProgressIndicator(),
            if (error != null)
              Text(error!, style: TextStyle(color: theme.colorScheme.error)),
            if (!busy && access == null)
              TextButton(onPressed: load, child: const Text('Retry')),
            Expanded(
              child: ListView(
                children: [
                  for (final section in sections.entries)
                    if (section.value.any(available.contains)) ...[
                      Padding(
                        padding: const EdgeInsets.fromLTRB(4, 12, 4, 6),
                        child: Text(
                          section.key,
                          style: theme.textTheme.labelLarge?.copyWith(
                            color: theme.colorScheme.primary,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      DecoratedBox(
                        decoration: BoxDecoration(
                          border: Border.all(
                            color: theme.dividerColor.withValues(alpha: .45),
                          ),
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: Column(
                          children: [
                            for (final key in section.value.where(
                              available.contains,
                            ))
                              SwitchListTile.adaptive(
                                contentPadding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 3,
                                ),
                                title: Text(
                                  labels[key] ?? key,
                                  style: theme.textTheme.bodyMedium?.copyWith(
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                subtitle: Text(
                                  descriptions[key] ??
                                      'Server-provided permission.',
                                  style: theme.textTheme.bodySmall,
                                ),
                                value: selected.contains(key),
                                onChanged: busy
                                    ? null
                                    : (checked) => setState(() {
                                        if (checked) {
                                          selected.add(key);
                                        } else {
                                          selected.remove(key);
                                        }
                                      }),
                              ),
                          ],
                        ),
                      ),
                    ],
                  const SizedBox(height: 12),
                  Text(
                    'Other workspace permissions are not editable through the current meeting-access API.',
                    style: theme.textTheme.bodySmall,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: busy && access != null
              ? null
              : () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: busy || !changed ? null : save,
          child: const Text('Save access'),
        ),
      ],
    );
  }
}
