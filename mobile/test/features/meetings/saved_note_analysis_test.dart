import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syntrace/features/meetings/data/models/knowledge_source_model.dart';
import 'package:syntrace/features/meetings/data/repositories/meeting_contract_repository.dart';
import 'package:syntrace/features/meetings/presentation/screens/meeting_contract_screen.dart';
import 'package:syntrace/features/projects/data/models/project_api_model.dart';

class _Repository extends Fake implements MeetingContractRepository {
  final requests = <Map<String, Object?>>[];
  @override
  Future<Set<String>> permissions() async => {
    'Meetings.Create',
    'Meetings.ReadPending',
  };

  @override
  Future<Map<String, dynamic>> create({
    required String projectId,
    required String sourceType,
    required String title,
    required DateTime date,
    String? text,
    String? pdfBase64,
    String? pdfKind,
    CancelToken? cancelToken,
    ProgressCallback? onSendProgress,
    List<String> glossary = const [],
    String? linkedSourceId,
  }) async {
    requests.add({
      'project': projectId,
      'type': sourceType,
      'title': title,
      'date': date,
      'text': text,
    });
    return {'sourceId': 'analysis', 'status': 'pending_review', 'items': []};
  }
}

void main() {
  testWidgets(
    'online and in-person options remain usable when the form reopens',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: MeetingContractScreen(
            repository: _Repository(),
            loadProjects: () async => [],
          ),
        ),
      );
      await tester.pumpAndSettle();
      for (final label in ['Online meeting', 'Offline meeting']) {
        await tester.tap(find.text('New meeting'));
        await tester.pumpAndSettle();
        await tester.tap(find.text(label));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Project meetings'));
        await tester.pumpAndSettle();
        expect(find.text('All'), findsOneWidget);
        await tester.pageBack();
        await tester.pumpAndSettle();
        expect(find.text(label), findsOneWidget);
        await tester.pageBack();
        await tester.pumpAndSettle();
      }
      await tester.tap(find.text('New meeting'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Offline meeting'));
      await tester.pumpAndSettle();
      for (var i = 0; i < 3; i++) {
        await tester.tap(find.text('Analyze a meeting'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      }
      await tester.tap(find.widgetWithText(ChoiceChip, 'In person'));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<ChoiceChip>(find.widgetWithText(ChoiceChip, 'In person'))
            .selected,
        isTrue,
      );
    },
  );

  for (final mode in KnowledgeMeetingMode.values) {
    testWidgets('saved ${mode.name} meeting opens ready for analysis', (
      tester,
    ) async {
      final repository = _Repository();
      final date = DateTime(2026, 11, 20);
      final note = KnowledgeSourceDetails(
        source: KnowledgeSourceSummary.fromJson({
          'id': 'note',
          'clientId': 'client',
          'projectId': 'project',
          'kind': 'MeetingNotes',
          'title': 'Kickoff',
          'version': 1,
          'status': 'Published',
        }),
        meetingMode: mode,
        meetingAt: date,
        sourceText: 'We agreed to export reports.',
      );
      await tester.pumpWidget(
        MaterialApp(
          home: MeetingContractScreen(
            savedNote: note,
            repository: repository,
            loadProjects: () async => [
              const ProjectApiModel(
                id: 'project',
                name: 'Portal',
                clientId: 'client',
              ),
              const ProjectApiModel(
                id: 'other',
                name: 'Other',
                clientId: 'other',
              ),
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();
      final online = mode == KnowledgeMeetingMode.online;
      expect(
        tester
            .widget<ChoiceChip>(
              find.widgetWithText(ChoiceChip, online ? 'Online' : 'In person'),
            )
            .selected,
        isTrue,
      );
      expect(repository.requests, isEmpty);
      final submit = find.text('Analyze meeting');
      await tester.ensureVisible(submit);
      await tester.pumpAndSettle();
      await tester.tap(submit);
      await tester.pumpAndSettle();
      expect(repository.requests.single, {
        'project': 'project',
        'type': online ? 'online' : 'offline',
        'title': 'Kickoff',
        'date': date,
        'text': note.sourceText,
      });
    });
  }
}
