import 'package:flutter/material.dart';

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
    return AlertDialog(
      title: Text('Meeting access for ${widget.roleName}'),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Changes apply to everyone assigned to this role.'),
              if (busy) const LinearProgressIndicator(),
              if (error != null) Text(error!),
              if (!busy && access == null)
                TextButton(onPressed: load, child: const Text('Retry')),
              for (final key in available)
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(labels[key] ?? key),
                  value: selected.contains(key),
                  onChanged: busy
                      ? null
                      : (checked) => setState(() {
                          if (checked == true) {
                            selected.add(key);
                          } else {
                            selected.remove(key);
                          }
                        }),
                ),
            ],
          ),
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
