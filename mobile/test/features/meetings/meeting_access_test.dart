import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syntrace/features/meetings/data/repositories/meeting_contract_repository.dart';
import 'package:syntrace/features/meetings/presentation/screens/meeting_contract_screen.dart';
import 'package:syntrace/features/role/presentation/screens/meeting_access_dialog.dart';

class _Access extends Fake implements MeetingContractRepository {
  Set<String> grants = {};
  @override
  Future<Set<String>> permissions() async => grants;
}

void main() {
  testWidgets(
    'missing access explains how to enable analysis and refresh loads new grants',
    (tester) async {
      final api = _Access();
      await tester.pumpWidget(
        MaterialApp(
          home: MeetingContractScreen(
            repository: api,
            loadProjects: () async => [],
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Meeting analysis access'), findsOneWidget);
      expect(find.text('Find a meeting by ID'), findsNothing);
      expect(find.text('Analyze a meeting'), findsNothing);
      api.grants = {'Meetings.Create', 'Meetings.ReadPending'};
      await tester.tap(find.text('Refresh access'));
      await tester.pumpAndSettle();
      expect(find.text('New meeting'), findsOneWidget);
      expect(find.text('Meeting analysis access'), findsNothing);
    },
  );
  testWidgets(
    'role editor saves only explicit choices and preserves existing grants',
    (tester) async {
      Set<String>? saved;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showDialog<void>(
                  context: context,
                  builder: (_) => MeetingAccessDialog(
                    roleName: 'Tester',
                    load: () async => (
                      available: {
                        'Meetings.Create',
                        'Meetings.ReadPending',
                        'Meetings.Delete',
                      },
                      granted: {'Meetings.ReadPending'},
                    ),
                    save: (value) async {
                      saved = value;
                      return null;
                    },
                  ),
                ),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<FilledButton>(
              find.widgetWithText(FilledButton, 'Save access'),
            )
            .onPressed,
        isNull,
      );
      await tester.tap(find.text('Create meetings'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save access'));
      await tester.pumpAndSettle();
      expect(saved, {'Meetings.Create', 'Meetings.ReadPending'});
    },
  );
}
