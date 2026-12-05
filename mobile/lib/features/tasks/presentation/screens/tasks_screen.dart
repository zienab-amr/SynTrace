import 'package:flutter/material.dart';
import 'package:syntrace/shared/widgets/layouts/app_page_scaffold.dart';
import '../widgets/tasks_browser.dart';

class TasksScreen extends StatelessWidget {
  const TasksScreen({super.key});
  @override
  Widget build(BuildContext context) => const AppPageScaffold(
    title: 'Tasks',
    subtitle: 'Read synchronized Jira issues across your projects',
    showBackButton: true,
    child: TasksBrowser(),
  );
}
