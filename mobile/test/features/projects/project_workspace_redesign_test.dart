import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syntrace/features/projects/data/models/project_api_model.dart';
import 'package:syntrace/features/projects/presentation/widgets/projects_grid.dart';
import 'package:syntrace/features/projects/presentation/widgets/project_card.dart';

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
    testWidgets('Project list is responsive at $size', (tester) async {
      await tester.binding.setSurfaceSize(size);
      addTearDown(() => tester.binding.setSurfaceSize(null));
      String? selected;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ProjectsGrid(
              projects: projects,
              onProjectTap: (project) => selected = project.id,
            ),
          ),
        ),
      );
      final first = tester.getTopLeft(find.byKey(const ValueKey('0')));
      final second = tester.getTopLeft(find.byKey(const ValueKey('1')));
      if (size.width >= 680) {
        final third = tester.getTopLeft(find.byKey(const ValueKey('2')));
        expect(
          third.dy,
          size.width >= 1020 ? equals(first.dy) : greaterThan(first.dy),
        );
        expect(second.dy, first.dy);
        expect(second.dx, greaterThan(first.dx));
      } else {
        expect(second.dy, greaterThan(first.dy));
      }
      await tester.tap(find.text('Project 0'));
      expect(selected, '0');
      expect(tester.takeException(), isNull);
    });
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
