import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';
import 'package:syntrace/core/theme/app_theme.dart';
import 'package:syntrace/features/meetings/data/repositories/meeting_contract_repository.dart';
import 'package:syntrace/features/meetings/presentation/screens/meeting_contract_screen.dart';
import 'package:syntrace/features/projects/data/models/project_api_model.dart';

// Standalone Flutter preview. All state is held in memory for this browser tab.
void main() =>
    showPreview(theme: AppTheme.lightTheme, darkTheme: AppTheme.darkTheme);

void showPreview({ThemeData? theme, ThemeData? darkTheme}) {
  final repository = _SampleMeetings();
  runApp(
    MaterialApp(
      title: 'Meeting AI preview',
      theme: theme,
      darkTheme: darkTheme,
      home: Banner(
        message: 'SAMPLE',
        location: BannerLocation.topEnd,
        child: MeetingContractScreen(
          repository: repository,
          loadProjects: () async => [
            const ProjectApiModel(
              id: 'sample',
              name: 'Sample project',
              clientId: 'sample',
            ),
          ],
        ),
      ),
    ),
  );
}

class _SampleMeetings implements MeetingContractRepository {
  final meetings = <String, Map<String, dynamic>>{};
  _SampleMeetings() {
    final example = add(
      'Release planning',
      'Mona: Users need a monthly PDF export.\nOmar: Could guests export it too?',
      '2026-11-28',
    );
    example['summary'] =
        'The team agreed on a monthly PDF export. Guest access is still open.';
    example['rejectedItems'] = 0;
    final items = example['items'] as List;
    items.first.addAll({
      'speaker': 'Mona',
      'userStory': 'As a user, I can export my monthly report as a PDF.',
      'acceptanceSaid': ['Export is available in PDF format.'],
      'acceptanceSuggested': [
        'Check the exported report for a month with no activity.',
      ],
      'drafts': [
        {
          'id': 'sample-export-draft',
          'title': 'Add monthly PDF export',
          'status': 'pending',
          'description': 'Export a monthly report as a PDF.',
        },
      ],
    });
    items.add(<String, dynamic>{
      'id': 'guests',
      'text': 'Proposed: Allow guests to export reports.',
      'type': 'requirement',
      'status': 'pending',
      'needsReview': true,
      'speaker': 'Omar',
      'evidence': 'Could guests export it too?',
      'evidenceLines': [2],
    });
    example['scope'] = {
      'agreed': ['sample-1-item'],
      'open': ['guests'],
    };
    add('Import follow-up', 'Sam: We need an import summary.', '2026-11-29')
      ..['status'] = 'failed'
      ..['items'] = <Map<String, dynamic>>[];
    final approved = add(
      'Approved kickoff',
      'Mona: Support PDF export.',
      '2026-11-27',
    );
    final followUp = add(
      'Client follow-up: export changes',
      'Client: We need Excel instead, PDF is not useful for our team.',
      '2026-11-30',
    );
    followUp['sourceType'] = 'online';
    followUp['summary'] =
        'The client requested Excel after agreeing to PDF at kickoff.';
    final change = (followUp['items'] as List).first;
    change.addAll({
      'needsReview': true,
      'relation': 'conflict',
      'speaker': 'Client',
      'relationNote':
          'Confirm whether Excel replaces the previously agreed PDF.',
      'relatedEarlier': [
        {
          'id': approved['sourceId'],
          'title': approved['title'],
          'meetingDate': approved['meetingDate'],
          'text': 'Support PDF export.',
        },
      ],
    });
    approved['status'] = 'approved';
    (approved['items'] as List).first['status'] = 'approved';
  }

  Map<String, dynamic> add(String title, String text, String date) {
    final id = 'sample-${meetings.length + 1}';
    return meetings[id] = {
      'sourceId': id,
      'sourceType': 'offline',
      'projectKey': 'sample',
      'meetingDate': date,
      'title': title,
      'status': 'pending_review',
      'summary':
          'Practice review with sample data. This preview uses the first line as evidence and keeps changes in this tab.',
      'notes': text,
      'items': <Map<String, dynamic>>[
        {
          'id': '$id-item',
          'type': 'requirement',
          'status': 'pending',
          'text': text.split('\n').first,
          'evidence': text.split('\n').first,
          'evidenceLines': [1],
        },
      ],
      'scope': {
        'agreed': ['$id-item'],
      },
    };
  }

  @override
  Future<Set<String>> permissions() async => {
    'Meetings.Create',
    'Meetings.ReadPending',
    'Meetings.ReadApproved',
    'Meetings.Approve',
    'Meetings.ManageLiveSessions',
  };
  @override
  Future<Map<String, dynamic>> get(String id) async =>
      meetings[id] ??
      (throw const FormatException('Meeting not found in this sample.'));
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
    if (pdfBase64 != null) {
      throw const FormatException(
        'Use text in this sample. PDF extraction runs on the AI service.',
      );
    }
    return add(title, text!, date.toIso8601String().split('T').first)
      ..['sourceType'] = sourceType
      ..['linkedSourceId'] = linkedSourceId;
  }

  @override
  Future<List<Map<String, dynamic>>> list(
    String projectKey, {
    String? status,
  }) async => [
    for (final m in meetings.values.toList().reversed)
      if (status == null || m['status'] == status)
        {
          ...m,
          'items': (m['items'] as List).length,
          'toReview': (m['items'] as List)
              .where((i) => i['needsReview'] == true)
              .length,
          'draftCount': (m['items'] as List).fold<int>(
            0,
            (n, i) => n + ((i['drafts'] as List?)?.length ?? 0),
          ),
          'conflicts': (m['items'] as List)
              .where((i) => i['relation'] == 'conflict')
              .length,
        },
  ];
  @override
  Future<Map<String, dynamic>> review(
    String id, {
    required List<String> approve,
    required List<String> delete,
    required Map<String, List<String>> links,
  }) async {
    final m = await get(id);
    final items = m['items'] as List;
    items.removeWhere((i) => delete.contains(i['id']));
    for (final i in items) {
      final drafts = i['drafts'] as List?;
      drafts?.removeWhere((draft) => delete.contains(draft['id']));
      for (final draft in drafts ?? const []) {
        if (approve.contains(draft['id'])) draft['status'] = 'approved';
      }
      if (approve.contains(i['id'])) i['status'] = 'approved';
    }
    if (items.every((i) => i['status'] == 'approved')) m['status'] = 'approved';
    return m;
  }

  @override
  Future<List<Map<String, dynamic>>> requirements(
    String projectKey, {
    String? query,
  }) async {
    const text = 'Support PDF export.';
    return [
      if (text.toLowerCase().contains((query ?? '').toLowerCase()))
        {
          'id': 'sample-export',
          'text': text,
          'status': 'active',
          'changes': [
            {
              'type': 'added',
              'after': text,
              'quote': text,
              'lines': [1],
              'meeting': 'Approved kickoff',
              'meetingDate': '2026-11-27',
            },
          ],
        },
    ];
  }

  @override
  Future<List<Map<String, dynamic>>> openQuestions(String projectKey) async => [
    {
      'text': 'Should guests have export access?',
      'meeting': 'Release planning',
      'meetingDate': '2026-11-28',
      'quote': 'Could guests export it too?',
    },
  ];

  final _lastQuestions = <String, String>{};
  final _liveTitles = <String, String>{};

  @override
  Future<Map<String, dynamic>> startLive(
    String projectKey, {
    String? title,
  }) async {
    final id = 'live-${_liveTitles.length + 1}';
    _liveTitles[id] = title ?? 'Sample live meeting';
    return {'sessionId': id, 'suggestions': []};
  }

  @override
  Future<Map<String, dynamic>> assistLive(
    String sessionId, {
    required String transcript,
    String? question,
    List<String> dismiss = const [],
  }) async {
    final previous = _lastQuestions[sessionId];
    if (question != null) _lastQuestions[sessionId] = question;
    return {
      'suggestions': [
        if (transcript.trim().isNotEmpty && !dismiss.contains('owner'))
          {
            'id': 'owner',
            'kind': 'ask_client',
            'text':
                'Sample question: Who will confirm the acceptance criteria?',
          },
      ],
      if (question != null)
        'answer': {
          'text': previous == null
              ? 'Sample answer: Ask who owns acceptance criteria.'
              : 'Following up on “$previous”, try asking: Who will sign off on the criteria?',
        },
    };
  }

  @override
  Future<Map<String, dynamic>> wrapUpLive(
    String sessionId,
    String transcript,
  ) async => {
    'suggestions': [
      {
        'id': 'wrap',
        'kind': 'ask_client',
        'text': 'Sample wrap-up: Confirm the owner and next steps.',
      },
    ],
  };

  @override
  Future<Map<String, dynamic>> endLive(
    String sessionId, {
    String? transcript,
    DateTime? date,
  }) async {
    final title = _liveTitles.remove(sessionId)!;
    return {
      if (transcript != null)
        'sourceId': add(
          title,
          transcript,
          (date ?? DateTime.now()).toIso8601String().split('T').first,
        )['sourceId'],
      'nextMeeting': {'notAsked': [], 'openQuestions': []},
    };
  }

  @override
  Future<Map<String, dynamic>> retry(String id) async {
    final meeting = await get(id);
    meeting['status'] = 'pending_review';
    meeting['summary'] = 'Sample retry completed. Review the original note.';
    return meeting;
  }

  @override
  Future<Map<String, dynamic>> document(String id) async {
    final m = await get(id);
    return {'text': m['notes'], 'status': m['status']};
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnsupportedError('This action requires a connected backend.');
}
