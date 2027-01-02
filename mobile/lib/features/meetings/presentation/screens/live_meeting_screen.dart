import 'package:syntrace/shared/widgets/layouts/app_page_scaffold.dart';
import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../../chat/data/models/chat_message.dart';
import '../../../chat/presentation/widgets/message_bubble.dart';
import '../../../chat/presentation/widgets/chat_input.dart';
import '../../data/repositories/meeting_contract_repository.dart';
import '../../data/repositories/meeting_notes_repository.dart';

/// A project the live meeting can belong to.
typedef LiveProject = ({String key, String name});

/// Help during a client meeting: paste the transcript as it grows and get questions to ask,
/// missing details, conflicts and risks. Nothing reaches Jira or the project's memory before the
/// meeting is reviewed and approved. Ending can send the transcript for review as a meeting; the
/// screen then pops with that meeting's id.
class LiveMeetingScreen extends StatefulWidget {
  const LiveMeetingScreen({
    super.key,
    required this.repository,
    required this.projects,
    required this.canSendForReview,
  });

  final MeetingContractRepository repository;
  final List<LiveProject> projects;
  final bool canSendForReview;

  @override
  State<LiveMeetingScreen> createState() => _LiveMeetingScreenState();
}

class _LiveMeetingScreenState extends State<LiveMeetingScreen> {
  static const maxTranscript = 400000;
  final _title = TextEditingController();
  final _transcript = TextEditingController();
  final _scroll = ScrollController();
  final _dismissed = <String>{};
  late String? _project = widget.projects.singleOrNull?.key;
  String? _session;
  List<Map<String, dynamic>> _suggestions = [];
  List<Map<String, dynamic>> _wrapUp = [];
  final _messages = <ChatMessage>[];
  Map<String, dynamic>? _ended;
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _title.dispose();
    _transcript.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
    } catch (error) {
      if (mounted) {
        setState(() => _error = MeetingNotesRepository.getErrorMessage(error));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  static List<Map<String, dynamic>> _rows(Object? value) => [
    for (final row in value as List? ?? const [])
      if (row is Map) Map<String, dynamic>.from(row),
  ];

  void _start() {
    final project = _project;
    if (project == null) {
      setState(() => _error = 'Select a project');
      return;
    }
    unawaited(
      _run(() async {
        final view = await widget.repository.startLive(
          project,
          title: _title.text.trim().isEmpty ? null : _title.text.trim(),
        );
        if (!mounted) return;
        setState(() {
          _session = view['sessionId'] as String;
          _suggestions = _rows(view['suggestions']);
        });
      }),
    );
  }

  Future<bool> _assist(String question) async {
    if (_busy) return false;
    if (question.length > 400) {
      setState(() => _error = 'Use up to 400 characters per meeting message.');
      return false;
    }
    var sent = false;
    await _run(() async {
      final result = await widget.repository.assistLive(
        _session!,
        transcript: _transcript.text,
        question: question.isEmpty ? null : question,
        dismiss: _dismissed.toList(),
      );
      if (!mounted) return;
      setState(() {
        final known = {for (final s in _suggestions) s['id']};
        _suggestions = [
          ..._suggestions,
          for (final s in _rows(result['suggestions']))
            if (!known.contains(s['id']) && !_dismissed.contains(s['id'])) s,
        ];
        if (question.isNotEmpty) {
          _addMessage(ChatRole.user, question);
          final answer = result['answer'];
          final quote = answer is Map ? answer['quote'] : null;
          _addMessage(
            ChatRole.ai,
            answer is Map && answer['text'] != null
                ? [answer['text'], if (quote != null) '“$quote”'].join('\n\n')
                : 'No answer was returned for this question.',
          );
        }
        sent = true;
      });
      if (question.isNotEmpty) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && _scroll.hasClients) {
            _scroll.jumpTo(_scroll.position.maxScrollExtent);
          }
        });
      }
    });
    return sent;
  }

  void _addMessage(ChatRole role, String text) {
    _messages.add(
      ChatMessage(
        id: '${_messages.length}',
        role: role,
        content: text,
        timestamp: DateTime.now(),
      ),
    );
  }

  void _dismiss(String id) => setState(() {
    _dismissed.add(id);
    _suggestions = [
      for (final s in _suggestions)
        if (s['id'] != id) s,
    ];
  });

  void _wrap() {
    if (_transcript.text.trim().isEmpty) {
      setState(() => _error = 'Paste the transcript before the wrap-up.');
      return;
    }
    unawaited(_wrapNow());
  }

  Future<void> _wrapNow() => _run(() async {
    final result = await widget.repository.wrapUpLive(
      _session!,
      _transcript.text,
    );
    if (mounted) setState(() => _wrapUp = _rows(result['suggestions']));
  });

  Future<void> _end() async {
    final hasText = _transcript.text.trim().isNotEmpty;
    final send = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('End the meeting?'),
        content: Text(
          hasText && widget.canSendForReview
              ? 'Send the transcript for review as a meeting? Its items reach the project only after approval.'
              : 'The help from this session is kept until it ends.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          if (hasText && widget.canSendForReview)
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('End without sending'),
            ),
          FilledButton(
            onPressed: () =>
                Navigator.pop(context, hasText && widget.canSendForReview),
            child: Text(
              hasText && widget.canSendForReview ? 'Send for review' : 'End',
            ),
          ),
        ],
      ),
    );
    if (send == null) return;
    await _run(() async {
      final result = await widget.repository.endLive(
        _session!,
        transcript: send ? _transcript.text : null,
        date: send ? DateTime.now() : null,
      );
      if (mounted) setState(() => _ended = result);
    });
  }

  @override
  Widget build(BuildContext context) => WorkspaceDetailScaffold(
    appBar: AppBar(title: const Text('Live meeting assistant')),
    bottomNavigationBar: _session != null && _ended == null
        ? Padding(
            padding: EdgeInsets.only(
              bottom: MediaQuery.viewInsetsOf(context).bottom,
            ),
            child: SafeArea(
              child: ChatInput(
                enabled: !_busy,
                hintText: 'Message the meeting assistant...',
                onSend: (message, _) => _assist(message),
              ),
            ),
          )
        : null,
    resizeToAvoidBottomInset: false,
    body: ListView(
      controller: _scroll,
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: EdgeInsets.all(MediaQuery.sizeOf(context).width < 600 ? 14 : 24),
      children: [
        if (_busy) const LinearProgressIndicator(),
        if (_error case final error?)
          Semantics(liveRegion: true, child: Text(error)),
        if (_session == null) ..._startForm(),
        if (_session != null && _ended == null) ..._live(context),
        if (_ended case final ended?) ..._summary(context, ended),
      ],
    ),
  );

  List<Widget> _startForm() => [
    const Text(
      'Get questions to ask, missing details and conflicts while the meeting is going on.',
    ),
    DropdownButtonFormField<String>(
      initialValue: _project,
      decoration: InputDecoration(
        labelText: 'Project',
        helperText: widget.projects.isEmpty
            ? 'No projects available. Check your project access and reopen this screen.'
            : _project == null
            ? 'Choose a project to enable live help.'
            : null,
      ),
      items: [
        for (final project in widget.projects)
          DropdownMenuItem(value: project.key, child: Text(project.name)),
      ],
      onChanged: _busy ? null : (value) => setState(() => _project = value),
    ),
    TextField(
      controller: _title,
      enabled: !_busy,
      maxLength: 300,
      decoration: const InputDecoration(labelText: 'Meeting title (optional)'),
    ),
    FilledButton(
      onPressed: _busy || _project == null ? null : _start,
      child: const Text('Start live help'),
    ),
  ];

  List<Widget> _live(BuildContext context) => [
    if (_project != null)
      ListTile(
        leading: const Icon(Icons.folder_outlined),
        title: Text(
          widget.projects.where((p) => p.key == _project).firstOrNull?.name ??
              _project!,
        ),
        subtitle: _title.text.trim().isEmpty ? null : Text(_title.text.trim()),
      ),
    ExpansionTile(
      title: const Text('Meeting transcript'),
      children: [
        TextField(
          controller: _transcript,
          enabled: !_busy,
          minLines: 2,
          maxLines: 6,
          maxLength: maxTranscript,
          decoration: const InputDecoration(labelText: 'Transcript so far'),
        ),
        TextButton(
          onPressed: _busy ? null : () => _assist(''),
          child: const Text('Get help'),
        ),
      ],
    ),
    Wrap(
      spacing: 8,
      children: [
        OutlinedButton(
          onPressed: _busy ? null : _wrap,
          child: const Text('Wrap up'),
        ),
        OutlinedButton(
          onPressed: _busy ? null : _end,
          child: const Text('End meeting'),
        ),
      ],
    ),
    if (_wrapUp.isNotEmpty) ...[
      Text('Before you end', style: Theme.of(context).textTheme.titleMedium),
      for (final s in _wrapUp) _suggestion(s, dismissible: false),
    ],
    if (_suggestions.isNotEmpty)
      Text('Suggestions', style: Theme.of(context).textTheme.titleMedium)
    else
      const Text('Ask a question below, or add the meeting transcript.'),
    for (final s in _suggestions) _suggestion(s, dismissible: true),
    for (final message in _messages)
      MessageBubble(key: ValueKey(message.id), message: message),
  ];

  Widget _suggestion(Map<String, dynamic> s, {required bool dismissible}) {
    final ref = s['ref'] is Map
        ? Map<String, dynamic>.from(s['ref'] as Map)
        : null;
    return Card(
      child: ListTile(
        leading: Icon(switch (s['kind']) {
          'ask_client' => Icons.record_voice_over_outlined,
          'missing' => Icons.playlist_add_outlined,
          'conflict' => Icons.compare_arrows,
          'risk' => Icons.warning_amber_outlined,
          'reminder' => Icons.history,
          _ => Icons.info_outline,
        }),
        title: SelectableText(s['text']?.toString() ?? ''),
        subtitle: Text(
          [
            _kind(s['kind']?.toString()),
            if (s['lines'] case final List lines when lines.isNotEmpty)
              'Lines ${lines.join(', ')}',
            if (s['quote'] case final quote?) '“$quote”',
            if (ref != null) 'Earlier: ${ref['text']}',
          ].join(' · '),
        ),
        trailing: dismissible
            ? IconButton(
                tooltip: 'Asked or not needed',
                icon: const Icon(Icons.check),
                onPressed: _busy ? null : () => _dismiss(s['id'] as String),
              )
            : null,
      ),
    );
  }

  static String _kind(String? kind) => switch (kind) {
    'ask_client' => 'Ask the client',
    'missing' => 'Missing detail',
    'conflict' => 'Conflict',
    'reminder' => 'Reminder',
    'risk' => 'Risk',
    'unverified' => 'Not confirmed',
    _ => 'Suggestion',
  };

  List<Widget> _summary(BuildContext context, Map<String, dynamic> ended) {
    final next = ended['nextMeeting'] is Map
        ? Map<String, dynamic>.from(ended['nextMeeting'] as Map)
        : const <String, dynamic>{};
    final notAsked = _rows(next['notAsked']);
    final open = _rows(next['openQuestions']);
    final sourceId = ended['sourceId'] as String?;
    return [
      Text('Meeting ended', style: Theme.of(context).textTheme.titleLarge),
      if (sourceId != null)
        FilledButton.icon(
          onPressed: () => Navigator.pop(context, sourceId),
          icon: const Icon(Icons.fact_check_outlined),
          label: const Text('Open the meeting for review'),
        ),
      Text(
        'For the next meeting',
        style: Theme.of(context).textTheme.titleMedium,
      ),
      if (notAsked.isEmpty && open.isEmpty) const Text('Nothing left to ask.'),
      for (final item in notAsked)
        ListTile(
          leading: const Icon(Icons.record_voice_over_outlined),
          title: Text(item['text']?.toString() ?? ''),
          subtitle: Text(_kind(item['kind']?.toString())),
        ),
      for (final question in open)
        ListTile(
          leading: const Icon(Icons.help_outline),
          title: Text(question['text']?.toString() ?? ''),
          subtitle: Text(
            [
              if (question['meeting'] case final meeting?) '$meeting',
              if (question['meetingDate'] case final date?) '$date',
            ].join(' · '),
          ),
        ),
    ];
  }
}
