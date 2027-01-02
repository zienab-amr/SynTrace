import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:syntrace/core/permissions/permission_cubit.dart';
import 'package:syntrace/core/permissions/permission_state.dart';
import 'package:syntrace/features/projects/data/models/project_api_model.dart';
import 'package:syntrace/shared/widgets/layouts/project_workflow_screen.dart';
import '../../data/repositories/tasks_repository.dart';
import '../cubit/tasks_cubit.dart';
import '../widgets/tasks_browser.dart';

class TasksScreen extends StatelessWidget {
  const TasksScreen({super.key});
  @override
  Widget build(BuildContext context) {
    final access = context.watch<PermissionCubit>().state;
    return _TaskDirectory(key: ObjectKey(access), access: access);
  }
}

class _TaskDirectory extends StatefulWidget {
  const _TaskDirectory({super.key, required this.access});
  final PermissionState access;

  @override
  State<_TaskDirectory> createState() => _TaskDirectoryState();
}

class _TaskDirectoryState extends State<_TaskDirectory> {
  ProjectApiModel? _project;

  Future<void> _choose() async {
    final selected = await chooseWorkspaceProject(context);
    if (!mounted || selected == null || widget.access.snapshot == null) return;
    setState(() => _project = selected);
  }

  @override
  Widget build(BuildContext context) {
    final canScope = TasksRepository.canRead(widget.access.allows, TaskScope.all);
    final project = canScope ? _project : null;
    return BlocProvider(
      key: ValueKey(project?.id),
      create: (_) => TasksCubit(projectId: project?.id),
      child: TasksBrowser(
        standalone: true,
        projectFilter: !canScope ? null : Row(
          children: [
            Expanded(
              child: OutlinedButton(
                onPressed: _choose,
                child: Row(
                  children: [
                    const Icon(Icons.folder_outlined, size: 18),
                    const SizedBox(width: 8),
                    Expanded(child: Text(project?.name ?? 'All projects',
                      maxLines: 1, overflow: TextOverflow.ellipsis)),
                    const Icon(Icons.expand_more_rounded),
                  ],
                ),
              ),
            ),
            if (project != null)
              IconButton(
                tooltip: 'Show all projects',
                onPressed: () => setState(() => _project = null),
                icon: const Icon(Icons.close),
              ),
          ],
        ),
      ),
    );
  }
}
