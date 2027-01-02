import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syntrace/core/theme/app_theme.dart';
import 'package:syntrace/shared/widgets/design_system/app_status_badge.dart';
import 'package:syntrace/shared/widgets/design_system/workspace_directory.dart';
import 'package:syntrace/shared/widgets/design_system/workspace_record_row.dart';

void main() {
  for (final width in [320.0, 640.0, 920.0, 1280.0]) {
    for (final dark in [false, true]) {
      testWidgets('Directory fits width $width with dark=$dark', (
        tester,
      ) async {
        await tester.binding.setSurfaceSize(Size(width, 800));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        int opened = 0;
        await tester.pumpWidget(
          MaterialApp(
            theme: dark ? AppTheme.darkTheme : AppTheme.lightTheme,
            home: Scaffold(
              body: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  children: [
                    const WorkspaceDirectoryMetrics(
                      metrics: [
                        ('All projects', 12),
                        ('In progress', 4),
                        ('Completed', 2),
                        ('On hold', null),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Expanded(
                      child: WorkspaceDirectory(
                        title: 'Project directory',
                        child: ListView(
                          children: [
                            WorkspaceRecordRow(
                              title: 'Engineering',
                              subtitle: 'Delivery workspace',
                              icon: Icons.folder_outlined,
                              status: const AppStatusBadge(
                                label: 'In progress',
                                tone: AppStatusTone.info,
                              ),
                              metadata: const Text('Jira linked'),
                              onTap: () => opened++,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('12'), findsOneWidget);
        expect(find.text('—'), findsOneWidget);
        expect(find.text('Engineering'), findsOneWidget);
        await tester.tap(find.text('Engineering'));
        expect(opened, 1);
        expect(tester.takeException(), isNull);
      });
    }
  }
}
