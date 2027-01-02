import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:syntrace/features/tasks/presentation/cubit/tasks_cubit.dart';
import 'package:syntrace/features/tasks/presentation/widgets/tasks_browser.dart';

class TasksListView extends StatelessWidget {
  final String projectId;
  final String? filterStatus;
  const TasksListView({super.key, required this.projectId, this.filterStatus});
  @override
  Widget build(BuildContext context) => BlocProvider(
    key: ValueKey((projectId, filterStatus)),
    create: (_) => TasksCubit(projectId: projectId, status: filterStatus),
    child: const Padding(padding: EdgeInsets.all(12), child: TasksBrowser()),
  );
}
