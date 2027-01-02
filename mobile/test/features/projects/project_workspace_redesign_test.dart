import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syntrace/features/projects/data/models/project_api_model.dart';
import 'package:syntrace/features/projects/presentation/widgets/projects_grid.dart';
import 'package:syntrace/features/projects/presentation/widgets/project_card.dart';
import 'package:syntrace/shared/widgets/design_system/workspace_record_row.dart';

void main() {
  final projects = List.generate(
    5,
    (i) => ProjectApiModel(
      id: '$i',
      name: 'Project $i',
      clientId: 'client',
      description: 'Engineering workspace',
      status: ProjectApiStatus.inProgress,
    ),
  );

  for (final size in const [
    Size(320, 640),
    Size(360, 800),
    Size(768, 800),
    Size(1024, 800),
    Size(1440, 900),
  ]) {
    for (final asSliver in [false, true]) {
      testWidgets('Project list is responsive at $size (sliver: $asSliver)', (
        tester,
      ) async {
        await tester.binding.setSurfaceSize(size);
        addTearDown(() => tester.binding.setSurfaceSize(null));

        String? selected;

        final grid = ProjectsGrid(
          projects: projects,
          asSliver: asSliver,
          onProjectTap: (project) => selected = project.id,
        );

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: asSliver ? CustomScrollView(slivers: [grid]) : grid,
            ),
          ),
        );

        await tester.pumpAndSettle();

        final firstFinder = find.byKey(const ValueKey('0'));
        final secondFinder = find.byKey(const ValueKey('1'));

        final first = tester.getTopLeft(firstFinder);
        final second = tester.getTopLeft(secondFinder);

        if (size.width > 760) {
          expect(tester.widget(firstFinder), isA<WorkspaceRecordRow>());
          expect(tester.widget(secondFinder), isA<WorkspaceRecordRow>());
          expect(second.dy, greaterThan(first.dy));
          expect(second.dx, closeTo(first.dx, 0.01));
        } else {
          expect(tester.widget(firstFinder), isA<ProjectCard>());
          expect(tester.widget(secondFinder), isA<ProjectCard>());
          expect(second.dy, greaterThan(first.dy));
        }

        await tester.tap(find.text('Project 0'));
        expect(selected, '0');
        expect(tester.takeException(), isNull);
      });
    }
  }

  testWidgets('Project card supports large text in dark mode', (tester) async {
    await tester.binding.setSurfaceSize(const Size(320, 700));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: Scaffold(
          body: MediaQuery(
            data: const MediaQueryData(textScaler: TextScaler.linear(1.8)),
            child: ListView(children: [ProjectCard(project: projects.first)]),
          ),
        ),
      ),
    );

    expect(find.text('Jira not linked'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
