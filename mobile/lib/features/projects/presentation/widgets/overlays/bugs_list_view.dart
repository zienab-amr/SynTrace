import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:syntrace/features/tasks/data/repositories/tasks_repository.dart';
import 'package:syntrace/features/tasks/presentation/cubit/tasks_cubit.dart';
import 'package:syntrace/features/tasks/presentation/widgets/tasks_browser.dart';

class BugsListView extends StatelessWidget {
  const BugsListView({super.key, required this.projectId});
  final String projectId;
  @override
  Widget build(BuildContext context) => BlocProvider(
    key: ValueKey(projectId),
    create: (_) => TasksCubit(projectId: projectId, scope: TaskScope.bugs),
    child: const Padding(padding: EdgeInsets.all(12), child: TasksBrowser()),
  );
}
