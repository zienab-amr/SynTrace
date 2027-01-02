import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syntrace/features/tasks/data/models/task_model.dart';
import 'package:syntrace/features/tasks/presentation/widgets/task_card.dart';

void main() {
  const task = TaskModel(
    id: 'id',
    projectId: 'p',
    title: 'Verify requirements',
    status: 'Custom review',
    priority: 'High',
    assigneeName: 'Unassigned',
    key: 'SYNT-12',
    issueType: 'Task',
    projectNames: ['Engineering'],
  );
  testWidgets('Preserves actual Jira labels and opens the issue', (
    tester,
  ) async {
    var opened = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TaskCard(task: task, onTap: () => opened = true),
        ),
      ),
    );
    expect(find.text('Custom review'), findsOneWidget);
    expect(find.text('High'), findsOneWidget);
    expect(find.text('Engineering'), findsOneWidget);
    await tester.tap(find.text('Verify requirements'));
    expect(opened, isTrue);
  });
  testWidgets('Missing values are not invented', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: TaskCard(
            task: TaskModel(
              id: 'id',
              projectId: 'p',
              title: 'Issue',
              status: '',
              priority: '',
              assigneeName: '',
            ),
          ),
        ),
      ),
    );
    expect(find.text('Status unavailable'), findsOneWidget);
    expect(find.text('Priority unavailable'), findsOneWidget);
    expect(find.text('Name unavailable'), findsOneWidget);
  });
  testWidgets('Task card fits narrow dark layout with scaled text', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(320, 700));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: Scaffold(
          body: MediaQuery(
            data: const MediaQueryData(textScaler: TextScaler.linear(1.8)),
            child: ListView(children: [TaskCard(task: task)]),
          ),
        ),
      ),
    );
    expect(tester.takeException(), isNull);
  });
}
