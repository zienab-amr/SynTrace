import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';
import 'package:syntrace/core/permissions/permission_detail_boundary.dart';
import 'package:syntrace/core/permissions/permission_runtime.dart';
import 'package:syntrace/core/permissions/permission_state.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../data/models/task_model.dart';
import '../../data/repositories/tasks_repository.dart';

Future<void> showTaskDetail(BuildContext context, String key) {
  final access = PermissionRuntime.instance.cubit.state;
  return showDialog<void>(
    context: context,
    builder: (_) => Dialog(
      child: PermissionDetailBoundary(
        access: access,
        child: _TaskDetail(keyValue: key, access: access),
      ),
    ),
  );
}

class _TaskDetail extends StatefulWidget {
  const _TaskDetail({required this.keyValue, required this.access});
  final String keyValue;
  final PermissionState access;
  @override
  State<_TaskDetail> createState() => _TaskDetailState();
}

class _TaskDetailState extends State<_TaskDetail> {
  final _token = CancelToken();
  late Future<TaskModel> _future;
  @override
  void initState() {
    super.initState();
    _future = TasksRepository().detail(widget.keyValue, _token);
  }

  @override
  void dispose() {
    _token.cancel('Task detail closed');
    super.dispose();
  }

  bool get _allowed =>
      identical(widget.access, PermissionRuntime.instance.cubit.state) &&
      widget.access.snapshot != null;
  Future<void> _openJira(Uri uri) async {
    if (!_allowed) return;
    bool opened = false;
    try {
      opened = await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (_) {
      /* show failure below */
    }
    if (!opened && mounted && _allowed) {
      ScaffoldMessenger.maybeOf(
        context,
      )?.showSnackBar(const SnackBar(content: Text('Unable to open Jira.')));
    }
  }

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: const BoxConstraints(maxWidth: 620, maxHeight: 640),
    child: Padding(
      padding: const EdgeInsets.all(20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  widget.keyValue,
                  style: Theme.of(context).textTheme.titleLarge,
                ),
              ),
              IconButton(
                onPressed: () => Navigator.pop(context),
                icon: const Icon(Icons.close),
              ),
            ],
          ),
          Flexible(
            child: FutureBuilder<TaskModel>(
              future: _future,
              builder: (context, snapshot) {
                if (!_allowed) return const Text('Access changed.');
                if (snapshot.connectionState != ConnectionState.done) {
                  return const Center(child: CircularProgressIndicator());
                }
                if (snapshot.hasError) {
                  final error = snapshot.error;
                  return SingleChildScrollView(
                    child: Column(
                      children: [
                        Text(
                          error is TasksFailure
                              ? error.message
                              : 'Unable to load issue details.',
                        ),
                        TextButton(
                          onPressed: () => setState(
                            () => _future = TasksRepository().detail(
                              widget.keyValue,
                              _token,
                            ),
                          ),
                          child: const Text('Retry'),
                        ),
                      ],
                    ),
                  );
                }
                final task = snapshot.data!;
                final url = Uri.tryParse(task.jiraUrl ?? '');
                return SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        task.title,
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                      const SizedBox(height: 12),
                      Text(
                        'Status: ${task.status.isEmpty ? 'Unknown' : task.status}',
                      ),
                      Text(
                        'Priority: ${task.priority.isEmpty ? 'Unknown' : task.priority}',
                      ),
                      Text('Issue type: ${task.issueType ?? 'Unknown'}'),
                      Text('Assignee: ${task.assigneeName}'),
                      Text('Due date: ${task.dueDate ?? 'Not provided'}'),
                      Text(
                        'Projects: ${task.projectNames.isEmpty ? 'No visible mapping' : task.projectNames.join(', ')}',
                      ),
                      Text(
                        'Sprints: ${task.sprintIds == null
                            ? 'Unknown'
                            : task.sprintIds!.isEmpty
                            ? 'None'
                            : task.sprintIds!.join(', ')}',
                      ),
                      const SizedBox(height: 16),
                      SelectableText(
                        task.description ?? 'No description provided.',
                      ),
                      if (url != null &&
                          url.scheme == 'https' &&
                          url.host.isNotEmpty &&
                          url.userInfo.isEmpty)
                        TextButton.icon(
                          onPressed: () => _openJira(url),
                          icon: const Icon(Icons.open_in_new),
                          label: const Text('Open in Jira'),
                        ),
                    ],
                  ),
                );
              },
            ),
          ),
        ],
      ),
    ),
  );
}
