import 'package:flutter/material.dart';
import '../widgets/tasks_browser.dart';

class TasksScreen extends StatelessWidget {
  const TasksScreen({super.key});
  @override
  Widget build(BuildContext context) => const TasksBrowser(standalone: true);
}
