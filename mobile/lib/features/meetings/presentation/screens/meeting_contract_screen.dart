import 'package:syntrace/shared/widgets/layouts/app_page_scaffold.dart';
import '../../data/models/meeting_publication_models.dart'
    show canInspectPublication;
import '../../data/repositories/meeting_publication_repository.dart';
import 'meeting_publication_screen.dart';

import 'package:dio/dio.dart';
import '../widgets/meeting_pdf_input.dart';
import '../widgets/original_pdf_page.dart';
import 'package:syntrace/core/permissions/permission_runtime.dart';

import '../../data/models/meeting_draft_review_policy.dart';
import '../../data/models/meeting_draft_review_request.dart';
import 'meeting_draft_editor_screen.dart';

import 'package:syntrace/core/permissions/permission_detail_boundary.dart';
import 'package:syntrace/core/permissions/permission_state.dart';
import 'package:syntrace/core/theme/app_spacing.dart';

import '../../data/models/knowledge_source_model.dart';

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';

import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';
import 'package:syntrace/core/router/routes.dart';
import 'package:syntrace/features/projects/data/models/project_api_model.dart';
import 'package:syntrace/features/projects/data/projects_repository.dart';

import '../../data/repositories/meeting_contract_repository.dart';
import '../../data/repositories/meeting_notes_repository.dart';
import '../widgets/details/meeting_analysis_details.dart';
import '../widgets/shared/text_edit_dialog.dart';
import 'live_meeting_screen.dart';
import 'meeting_document_screen.dart';
import 'open_questions_screen.dart';
import 'project_requirements_screen.dart';

enum _MeetingPage { online, offline, projects, detail }

class MeetingContractScreen extends StatefulWidget {
  const MeetingContractScreen({
    super.key,
    this.initialMeetingId,
    this.embedded = false,
    this.savedNote,
    this.repository,
    this.loadProjects,
    this.access,
  }) : _page = _MeetingPage.projects,
       _initialProject = null;

  const MeetingContractScreen._page(
    this._page, {
    required this.repository,
    required this.loadProjects,
    required this.access,
    this.initialMeetingId,
    String? project,
  }) : _initialProject = project,
       embedded = false,
       savedNote = null;

  final String? _initialProject;
  final _MeetingPage _page;
  final String? initialMeetingId;
  final bool embedded;
  final KnowledgeSourceDetails? savedNote;
  final MeetingContractRepository? repository;
  final Future<List<ProjectApiModel>> Function()? loadProjects;
  final PermissionState? access;

  @override
  State<MeetingContractScreen> createState() => _MeetingContractScreenState();
}

class _MeetingContractScreenState extends State<MeetingContractScreen> {
  late final _api = widget.repository ?? MeetingContractRepository();
  final _form = GlobalKey<FormState>();
  final _title = TextEditingController();
  final _text = TextEditingController();
  final _glossary = TextEditingController();
  Uint8List? _pdfBytes;
  String? _pdfName;
  CancelToken? _upload;
  int? _percent;
  MeetingPdfKind _pdfKind = MeetingPdfKind.clientDocument;
  final _publishedKeys = <String, String>{};
  final _approve = <String>{};
  final _remove = <String>{};
  final _links = <String, Set<String>>{};
  Set<String>? _permissions;
  List<ProjectApiModel> _projects = [];
  Map<String, dynamic>? _meeting;
  String? _project;
  String? _error;
  String _type = 'online';
  DateTime _date = DateTime.now();
  Timer? _poll;
  bool _busy = false;
  CancelToken? _draftReviewToken;
  String _section = 'Overview';
  final _recent = <String, String>{};
  String? _listProject;
  String? _listStatus;
  List<Map<String, dynamic>>? _meetings;

  bool get _canCreate =>
      _permissions?.containsAll({'Meetings.Create', 'Meetings.ReadPending'}) ??
      false;

  bool _can(String permission) => _permissions?.contains(permission) ?? false;

  bool get _canRead =>
      _can('Meetings.ReadApproved') || _can('Meetings.ReadPending');

  String _projectName(String key) =>
      _projects.where((p) => p.id == key).firstOrNull?.name ??
      'Project unavailable';

  @override
  void initState() {
    super.initState();
    if (widget._page == _MeetingPage.offline) _type = 'offline';
    if (widget._page == _MeetingPage.online) {
      _pdfKind = MeetingPdfKind.transcript;
    }
    final note = widget.savedNote;
    if (note != null) {
      _title.text = note.title;
      _text.text = note.sourceText ?? '';
      _date = note.meetingAt?.toLocal() ?? _date;
      _type = switch (note.meetingMode) {
        KnowledgeMeetingMode.online => 'online',
        KnowledgeMeetingMode.inPerson => 'offline',
        null => 'note',
      };
    }
    unawaited(_load());
  }

  @override
  void dispose() {
    _upload?.cancel();
    _draftReviewToken?.cancel();
    _poll?.cancel();
    _title.dispose();
    _text.dispose();
    _glossary.dispose();
    super.dispose();
  }

  Widget _protected(Widget child) {
    final access = widget.access;
    return access == null
        ? child
        : PermissionDetailBoundary(access: access, child: child);
  }

  Future<void> _load() => _perform(() async {
    final permissions = (await _api.permissions()).toSet();
    final access = widget.access;
    if (access != null) {
      permissions.removeWhere((key) => !access.allows(key));
    }
    final needsProjects = {
      'Meetings.Create',
      'Meetings.ReadPending',
      'Meetings.ReadApproved',
      'Meetings.ManageLiveSessions',
    }.any(permissions.contains);
    var projects = <ProjectApiModel>[];
    // A direct review already has a scoped source. Loading every project
    // delays the review and can fail for otherwise authorized reviewers.
    if (needsProjects && _page != _MeetingPage.detail) {
      try {
        projects =
            await (widget.loadProjects ??
                () => ProjectsRepository().getProjects())();
      } catch (_) {
        // A meeting opened from the chat still shows without the project list.
      }
    }
    if (!mounted) return;
    setState(() {
      _permissions = permissions;
      final note = widget.savedNote;
      _projects = note == null
          ? projects
          : projects
                .where(
                  (p) =>
                      p.clientId == note.source.clientId &&
                      (note.source.projectId == null ||
                          p.id == note.source.projectId),
                )
                .toList();
      if (_projects.any((p) => p.id == widget._initialProject)) {
        _project = widget._initialProject;
      }
      if (note != null && _projects.length == 1) _project = _projects.single.id;
    });
    if (_page == _MeetingPage.projects && _canRead && _projects.isNotEmpty) {
      final selected = _projects.any((p) => p.id == _listProject)
          ? _listProject!
          : _project ?? _projects.first.id;
      setState(() => _listProject = selected);
      final rows = await _api.list(selected, status: _listStatus);
      if (mounted) setState(() => _meetings = rows);
    }
    final initial = widget.initialMeetingId;
    if (initial != null && _meeting == null) {
      _show(await _api.get(initial), reset: true);
    }
  });

  Future<void> _perform(Future<void> Function() action) async {
    if (_busy || (widget.access != null && widget.access!.snapshot == null)) {
      return;
    }
    _poll?.cancel();
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
    } catch (error) {
      if (mounted) {
        setState(() {
          _error = switch (error) {
            FormatException e => e.message,
            DioException e when _type == 'pdf' && CancelToken.isCancel(e) =>
              'Upload stopped on this device. Check Project meetings before retrying in case the server received the file.',
            DioException e
                when _type == 'pdf' &&
                    _upload != null &&
                    (e.response == null ||
                        const [
                          502,
                          503,
                          504,
                        ].contains(e.response?.statusCode)) =>
              'Upload could not be confirmed. Check Project meetings before retrying.',
            DioException e
                when _type == 'pdf' && e.response?.statusCode == 413 =>
              'Split this PDF into smaller files. Use up to 10 MiB, 100 pages and 12 scanned pages.',
            DioException e
                when _type == 'pdf' && e.response?.statusCode == 422 =>
              'Check that the PDF is unlocked and readable. Try a clearer scan or paste the text.',
            _ => MeetingNotesRepository.getErrorMessage(error),
          };
        });
      }
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _upload = null;
          _percent = null;
        });
        final current = _meeting;
        if (_error == null && current?['status'] == 'processing') {
          final id = current!['sourceId'] as String;
          _poll = Timer(
            const Duration(seconds: 3),
            () => _open(id, reset: false),
          );
        }
      }
    }
  }

  void _show(Map<String, dynamic> meeting, {bool reset = false}) {
    if (!mounted) return;
    final id = meeting['sourceId'] as String;
    setState(() {
      if (_meeting?['sourceId'] != id) _section = 'Overview';
      // Review and retry responses omit the backend-only availability flag.
      _meeting = {
        if (_meeting?['sourceId'] == id && _meeting?['hasOriginalPdf'] == true)
          'hasOriginalPdf': true,
        ...meeting,
      };
      _recent[id] = meeting['title']?.toString() ?? 'Untitled meeting';
      if (reset) {
        _pdfBytes = null;
        _pdfName = null;
        _approve.clear();
        _remove.clear();
        _links.clear();
      }
    });
  }

  void _open(String id, {bool reset = true}) {
    if (_page == _MeetingPage.projects && id.isNotEmpty) {
      _recent.putIfAbsent(id, () => 'Meeting');
      _navigate(_MeetingPage.detail, meetingId: id);
      return;
    }
    if (id.isEmpty) return;
    unawaited(_perform(() async => _show(await _api.get(id), reset: reset)));
  }

  Future<void> _pickPdf() => _perform(() async {
    final picked = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: const ['pdf'],
      withReadStream: true,
      withData: false,
    );
    if (!mounted || picked == null || picked.files.isEmpty) return;
    final file = picked.files.single;
    // Never submit an older attachment after a failed replacement.
    setState(() {
      _pdfBytes = null;
      _pdfName = null;
    });
    final stream =
        file.readStream ??
        (file.bytes == null ? null : Stream<List<int>>.value(file.bytes!));
    if (stream == null) throw const FormatException('Could not read the PDF.');
    final bytes = await readMeetingPdf(stream, file.size);
    if (!mounted) return;
    setState(() {
      _pdfBytes = bytes;
      _pdfName = file.name;
    });
  });

  Future<void> _openDocument(String id, String status) async {
    final canEdit =
        status == 'pending_review' &&
        (_permissions?.containsAll({'Meetings.Edit', 'Meetings.ReadPending'}) ??
            false);
    final result = await Navigator.push<Map<String, dynamic>>(
      context,
      MaterialPageRoute(
        builder: (_) => _protected(
          MeetingDocumentScreen(
            repository: _api,
            meetingId: id,
            canEdit: canEdit,
            canRewrite:
                canEdit &&
                (_permissions?.contains('Meetings.UseAgent') ?? false),
          ),
        ),
      ),
    );
    if (mounted && result != null) _show(result, reset: true);
  }

  Future<void> _downloadPdf(String id, {bool original = false}) =>
      _perform(() async {
        final bytes = original
            ? await _api.originalPdf(id)
            : await _api.requirementsPdf(id);
        if (!mounted) return;
        await FilePicker.platform.saveFile(
          fileName: original ? 'meeting-$id.pdf' : 'requirements-$id.pdf',
          bytes: bytes,
          type: FileType.custom,
          allowedExtensions: const ['pdf'],
        );
      });

  void _create() {
    final project = _project;
    if (!(_form.currentState?.validate() ?? false) || project == null) return;
    final bytes = _type == 'pdf' ? _pdfBytes : null;
    if (_type == 'pdf' && bytes == null) {
      setState(() => _error = 'Choose a PDF to continue.');
      return;
    }
    unawaited(
      _perform(() async {
        final upload = bytes == null ? null : CancelToken();
        if (upload != null) setState(() => _upload = upload);
        final result = await _api.create(
          cancelToken: upload,
          onSendProgress: upload == null
              ? null
              : (sent, total) {
                  if (!mounted ||
                      upload.isCancelled ||
                      !identical(_upload, upload) ||
                      total <= 0) {
                    return;
                  }
                  final percent = (sent * 100 ~/ total).clamp(0, 100);
                  if (_percent != percent) setState(() => _percent = percent);
                },
          projectId: project,
          sourceType: _type,
          title: _title.text.trim(),
          date: _date,
          text: bytes == null ? _text.text.trim() : null,
          pdfBase64: bytes == null ? null : base64Encode(bytes),
          pdfKind: bytes == null ? null : _pdfKind.value,
          glossary: _glossary.text
              .split(',')
              .map((term) => term.trim())
              .where((term) => term.isNotEmpty)
              .toSet()
              .toList(),
        );
        if (!mounted ||
            (widget.access != null && widget.access!.snapshot == null)) {
          return;
        }
        _show(result, reset: true);
      }),
    );
  }

  void _review(String id) => unawaited(
    _perform(() async {
      _show(
        await _api.review(
          id,
          approve: _approve.toList(),
          delete: _remove.toList(),
          links: {
            for (final entry in _links.entries)
              if (entry.value.isNotEmpty) entry.key: entry.value.toList(),
          },
        ),
        reset: true,
      );
    }),
  );

  _MeetingPage get _page {
    if (widget.initialMeetingId != null) return _MeetingPage.detail;
    if (widget.savedNote != null) {
      return widget.savedNote!.meetingMode == KnowledgeMeetingMode.online
          ? _MeetingPage.online
          : _MeetingPage.offline;
    }
    return widget._page;
  }

  Future<void> _navigate(_MeetingPage page, {String? meetingId}) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => _protected(
          MeetingContractScreen._page(
            page,
            repository: _api,
            loadProjects: widget.loadProjects,
            initialMeetingId: meetingId,
            project: _listProject ?? _project,
            access: widget.access,
          ),
        ),
      ),
    );
    if (mounted && _page == _MeetingPage.projects && _canRead) _loadMeetings();
  }

  Future<void> _newMeeting() async {
    final page = await showModalBottomSheet<_MeetingPage>(
      context: context,
      showDragHandle: true,
      builder: (sheet) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              title: Text(
                'New meeting',
                style: Theme.of(sheet).textTheme.titleLarge,
              ),
            ),
            for (final (page, title, caption, icon) in [
              (
                _MeetingPage.online,
                'Online meeting',
                'Analyze a transcript from a call',
                Icons.videocam_outlined,
              ),
              (
                _MeetingPage.offline,
                'Offline meeting',
                'Add in-person notes or a PDF',
                Icons.groups_outlined,
              ),
            ])
              ListTile(
                leading: Icon(icon),
                title: Text(title),
                subtitle: Text(caption),
                onTap: () => Navigator.pop(sheet, page),
              ),
          ],
        ),
      ),
    );
    if (mounted && page != null) await _navigate(page);
  }

  Widget _destination(
    String title,
    String subtitle,
    IconData icon,
    _MeetingPage page,
  ) => Card(
    child: ListTile(
      leading: Icon(icon),
      title: Text(title),
      subtitle: Text(subtitle),
      trailing: const Icon(Icons.chevron_right),
      onTap: () => _navigate(page),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final meeting = _meeting;
    final theme = Theme.of(context);
    final width = MediaQuery.sizeOf(context).width;
    final horizontal = widget.embedded ? 0.0 : (width < 600 ? 14.0 : 24.0);
    return WorkspaceDetailScaffold(
      appBar: widget.embedded
          ? null
          : AppBar(
              title: Text(switch (_page) {
                _MeetingPage.online => 'Online meeting',
                _MeetingPage.offline => 'Offline meeting',
                _MeetingPage.projects => 'Project meetings',
                _ => 'Meeting AI',
              }),
            ),
      body: ListView(
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        padding: EdgeInsets.symmetric(
          horizontal: horizontal,
          vertical: AppSpacing.lg,
        ),
        children: [
          if (_busy && _upload == null) const LinearProgressIndicator(),
          if (_error case final error?)
            Semantics(liveRegion: true, child: Text(error)),
          if (!_busy &&
              (_permissions == null ||
                  (_error != null &&
                      meeting == null &&
                      (widget.initialMeetingId != null ||
                          _page == _MeetingPage.projects))))
            TextButton(onPressed: _load, child: const Text('Retry')),
          if (_permissions != null) ...[
            if (_page == _MeetingPage.projects) ...[
              Wrap(
                spacing: 8,
                runSpacing: 4,
                children: [
                  if (_can('Meetings.ReadApproved')) ...[
                    TextButton.icon(
                      icon: const Icon(Icons.history_edu_outlined),
                      label: const Text('Requirements'),
                      onPressed: _busy
                          ? null
                          : () => _openProjectScreen(requirements: true),
                    ),
                    TextButton.icon(
                      icon: const Icon(Icons.help_outline),
                      label: const Text('Open questions'),
                      onPressed: _busy
                          ? null
                          : () => _openProjectScreen(requirements: false),
                    ),
                  ],
                  if (GoRouter.maybeOf(context) != null &&
                      (_can('Meetings.UseAgent') ||
                          _can('Meetings.ReadApproved')))
                    TextButton.icon(
                      icon: const Icon(Icons.forum_outlined),
                      label: const Text('AI assistant'),
                      onPressed: () => context.push(AppRoutes.chat),
                    ),
                ],
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 10,
                runSpacing: 8,
                children: [
                  if (_canCreate)
                    FilledButton.icon(
                      onPressed: _busy ? null : _newMeeting,
                      icon: const Icon(Icons.add),
                      label: const Text('New meeting'),
                    ),
                  if (_can('Meetings.ManageLiveSessions'))
                    OutlinedButton.icon(
                      onPressed: _busy || _projects.isEmpty ? null : _openLive,
                      icon: const Icon(Icons.forum_outlined),
                      label: const Text('Start live meeting'),
                    ),
                ],
              ),
              if (_canRead) _meetingsList(context),
            ],
            if (_page != _MeetingPage.detail && !_canCreate)
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Meeting analysis access',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      const Text(
                        'To analyze a transcript, ask your organization manager for Create and Read pending meetings on your role.',
                      ),
                      Wrap(
                        spacing: 8,
                        children: [
                          if (widget.access?.allows('Roles.Read') == true &&
                              widget.access?.allows(
                                    'Roles.ManagePermissions',
                                  ) ==
                                  true)
                            TextButton(
                              onPressed: _busy
                                  ? null
                                  : () async {
                                      await context.push(AppRoutes.roles);
                                      if (mounted) await _load();
                                    },
                              child: const Text('Manage role access'),
                            ),
                          TextButton(
                            onPressed: _busy ? null : _load,
                            child: const Text('Refresh access'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            if ((_page == _MeetingPage.online ||
                    _page == _MeetingPage.offline) &&
                _canCreate)
              Card(
                clipBehavior: Clip.antiAlias,
                child: ExpansionTile(
                  initiallyExpanded: widget.savedNote != null,
                  childrenPadding: const EdgeInsets.all(AppSpacing.lg),
                  shape: const Border(),
                  collapsedShape: const Border(),
                  key: const PageStorageKey('meeting-create'),
                  leading: const Icon(Icons.note_add_outlined),
                  title: const Text('Analyze a meeting'),
                  subtitle: Text(
                    _page == _MeetingPage.online
                        ? 'Transcript, notes or PDF'
                        : 'In-person notes or PDF',
                  ),
                  children: [_createForm(context)],
                ),
              ),
            if (_page == _MeetingPage.online &&
                _can('Meetings.ManageLiveSessions'))
              Card(
                margin: const EdgeInsets.only(top: 10),
                color: theme.colorScheme.primaryContainer,
                clipBehavior: Clip.antiAlias,
                child: ListTile(
                  textColor: theme.colorScheme.onPrimaryContainer,
                  iconColor: theme.colorScheme.onPrimaryContainer,
                  leading: const Icon(Icons.forum_outlined),
                  title: const Text('Start live meeting'),
                  subtitle: const Text(
                    'Paste the conversation as it happens and get questions to ask',
                  ),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: _busy ? null : _openLive,
                ),
              ),
            if (GoRouter.maybeOf(context) != null &&
                _page != _MeetingPage.projects &&
                _page != _MeetingPage.detail &&
                (_can('Meetings.UseAgent') || _can('Meetings.ReadApproved')))
              ListTile(
                leading: const Icon(Icons.forum_outlined),
                title: const Text('Meeting assistant'),
                subtitle: const Text(
                  'Ask about requirements and open questions',
                ),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => context.push(AppRoutes.chat),
              ),
            if (_page != _MeetingPage.detail &&
                _page != _MeetingPage.projects &&
                _canRead)
              _destination(
                'Project meetings',
                'Browse meetings by project',
                Icons.calendar_month_outlined,
                _MeetingPage.projects,
              ),
            const SizedBox(height: 24),
            if (_page == _MeetingPage.projects &&
                _canRead &&
                _recent.isNotEmpty)
              ExpansionTile(
                title: const Text('Recently opened meetings'),
                leading: const Icon(Icons.search),
                children: [
                  if (_recent.isNotEmpty) ...[
                    const ListTile(title: Text('Opened this session')),
                    for (final entry in _recent.entries.toList().reversed)
                      ListTile(
                        title: Text(entry.value),
                        onTap: _busy ? null : () => _open(entry.key),
                      ),
                  ],
                ],
              ),
          ],
          if (meeting != null) _result(meeting),
        ],
      ),
    );
  }

  Future<String?> _pickProject(String title) async {
    if (_projects.length == 1) return _projects.single.id;
    return showDialog<String>(
      context: context,
      builder: (context) => SimpleDialog(
        title: Text(title),
        children: [
          if (_projects.isEmpty)
            const Padding(
              padding: EdgeInsets.all(16),
              child: Text('No projects are available.'),
            ),
          for (final project in _projects)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(context, project.id),
              child: Text(project.name),
            ),
        ],
      ),
    );
  }

  Future<void> _openProjectScreen({required bool requirements}) async {
    final project =
        _listProject ??
        await _pickProject(
          requirements
              ? 'Requirements of which project?'
              : 'Open questions of which project?',
        );
    if (project == null || !mounted) return;
    await Navigator.push<void>(
      context,
      MaterialPageRoute(
        builder: (_) => _protected(
          requirements
              ? ProjectRequirementsScreen(
                  repository: _api,
                  projectKey: project,
                  projectName: _projectName(project),
                  canEdit: _can('Meetings.Edit'),
                  access: widget.access,
                )
              : OpenQuestionsScreen(
                  repository: _api,
                  projectKey: project,
                  projectName: _projectName(project),
                ),
        ),
      ),
    );
  }

  Future<void> _openLive() async {
    final sourceId = await Navigator.push<String>(
      context,
      MaterialPageRoute(
        builder: (_) => _protected(
          LiveMeetingScreen(
            repository: _api,
            projects: [
              for (final p in _projects)
                if (_page != _MeetingPage.projects ||
                    _listProject == null ||
                    p.id == _listProject)
                  (key: p.id, name: p.name),
            ],
            canSendForReview: _canCreate,
          ),
        ),
      ),
    );
    if (sourceId != null && mounted) _open(sourceId);
  }

  void _loadMeetings() {
    final project = _listProject;
    if (project == null) return;
    unawaited(
      _perform(() async {
        final found = await _api.list(project, status: _listStatus);
        if (mounted) setState(() => _meetings = found);
      }),
    );
  }

  Widget _meetingsList(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 16),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_projects.isEmpty) const Text('No projects available.'),
        if (_projects.isNotEmpty)
          DropdownButtonFormField<String>(
            initialValue: _listProject,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Project'),
            items: [
              for (final project in _projects)
                DropdownMenuItem(
                  value: project.id,
                  child: Text(project.name, overflow: TextOverflow.ellipsis),
                ),
            ],
            onChanged: _busy
                ? null
                : (value) {
                    setState(() {
                      _listProject = value;
                      _meetings = null;
                    });
                    _loadMeetings();
                  },
          ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          children: [
            for (final (value, label) in [
              (null, 'All'),
              if (_can('Meetings.ReadPending'))
                ('pending_review', 'Needs review'),
              ('approved', 'Approved'),
              if (_can('Meetings.ReadPending')) ('failed', 'Failed'),
            ])
              ChoiceChip(
                showCheckmark: false,
                label: Text(label),
                selected: _listStatus == value,
                onSelected: _busy || _listProject == null
                    ? null
                    : (_) {
                        setState(() => _listStatus = value);
                        _loadMeetings();
                      },
              ),
          ],
        ),
        if (_meetings case final meetings?) ...[
          if (meetings.isEmpty)
            ListTile(
              title: Text(
                _listStatus == null
                    ? 'No meetings yet.'
                    : 'No meetings with this status.',
              ),
            ),
          for (final m in meetings)
            Card(
              margin: const EdgeInsets.only(top: 8),
              clipBehavior: Clip.antiAlias,
              child: ListTile(
                contentPadding: const EdgeInsets.symmetric(
                  vertical: 6, horizontal: 12,
                ),
                leading: MediaQuery.sizeOf(context).width < 400 ||
                        MediaQuery.textScalerOf(context).scale(14) > 18
                    ? null : Icon(switch (m['status']) {
                  'approved' => Icons.check_circle_outline,
                  'pending_review' => Icons.rate_review_outlined,
                  'failed' => Icons.error_outline,
                  _ => Icons.hourglass_empty,
                }),
                title: Text(m['title']?.toString() ?? 'Untitled meeting'),
                subtitle: Text(
                  [
                    _statusLabel(m['status']?.toString() ?? ''),
                    if (m['sourceType'] case final String type)
                      switch (m['pdfKind']) {
                        'transcript' => 'Transcript PDF',
                        'client_document' => 'Client PDF',
                        _ => type == 'offline' ? 'In person' : type,
                      },
                    if ((m['conflicts'] as num? ?? 0) > 0)
                      "${m['conflicts']} conflict${m['conflicts'] == 1 ? '' : 's'}",
                    if ((m['draftCount'] as num? ?? 0) > 0)
                      "${m['draftCount']} Jira draft${m['draftCount'] == 1 ? '' : 's'}",
                    if (m['meetingDate'] case final date?) '$date',
                    '${m['items'] ?? 0} items',
                    if ((m['toReview'] as num? ?? 0) > 0)
                      '${m['toReview']} to review',
                    if (m['linkedSourceId'] != null) 'correction',
                  ].join(' · '),
                ),
                trailing: m['status'] == 'failed' && _canCreate
                    ? TextButton(
                        onPressed: _busy
                            ? null
                            : () => _perform(() async {
                                await _api.retry(m['sourceId'] as String);
                                final rows = await _api.list(
                                  _listProject!,
                                  status: _listStatus,
                                );
                                if (mounted) setState(() => _meetings = rows);
                              }),
                        child: const Text('Retry'),
                      )
                    : TextButton(
                        onPressed: _busy
                            ? null
                            : () => _open(m['sourceId'] as String),
                        child: Text(
                          m['status'] == 'pending_review' ? 'Review' : 'Open',
                        ),
                      ),
                onTap: _busy ? null : () => _open(m['sourceId'] as String),
              ),
            ),
        ],
      ],
    ),
  );

  static String _statusLabel(String status) => switch (status) {
    'processing' => 'Processing',
    'pending_review' => 'Pending review',
    'approved' => 'Approved',
    'failed' => 'Failed',
    _ => status,
  };

  void _retry(String id) =>
      unawaited(_perform(() async => _show(await _api.retry(id), reset: true)));

  Future<void> _addCorrection(Map<String, dynamic> meeting) async {
    final text = await TextEditDialog.show(
      context,
      const TextEditDialog(
        title: 'Add a correction',
        label: 'What changed or was wrong',
        helperText: 'It is analyzed as a note linked to this meeting.',
        action: 'Analyze correction',
        maxLength: 40000,
        minLines: 3,
        maxLines: 8,
      ),
    );
    if (text == null || text.isEmpty || !mounted) return;
    final original = meeting['sourceId'] as String;
    await _perform(() async {
      _show(
        await _api.create(
          projectId: meeting['projectKey'] as String,
          sourceType: 'note',
          title: 'Correction: ${meeting['title'] ?? original}',
          date: DateTime.now(),
          text: text,
          linkedSourceId: original,
        ),
        reset: true,
      );
    });
  }

  Future<void> _delete(String id) async {
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete this meeting?'),
        content: const Text(
          'Its items, drafts and project history are removed. This cannot be undone.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (sure != true || !mounted) return;
    await _perform(() async {
      await _api.delete(id);
      if (!mounted) return;
      setState(() {
        _meeting = null;
        _recent.remove(id);
        _meetings = _meetings?.where((m) => m['sourceId'] != id).toList();
      });
    });
  }

  bool _canReviewDraft(
    Map<String, dynamic> meeting,
    Map<String, dynamic> item,
    Map<String, dynamic> draft,
  ) {
    if (_busy || _publishedKeys.containsKey(draft['id'])) {
      return false;
    }

    bool allows(String key) =>
        _can(key) && PermissionRuntime.instance.cubit.allows(key);

    return MeetingDraftReviewPolicy.isReviewable(
          meeting: meeting,
          item: item,
          draft: draft,
        ) &&
        (MeetingDraftReviewPolicy.canSave(allows) ||
            MeetingDraftReviewPolicy.canApprove(allows));
  }

  Future<void> _reviewDraft(
    Map<String, dynamic> meeting,
    Map<String, dynamic> item,
    Map<String, dynamic> draft,
  ) async {
    if (!_canReviewDraft(meeting, item, draft)) return;

    final id = meeting['sourceId'];
    final project = meeting['projectKey'];
    final draftId = draft['id'];
    final revision = MeetingDraftReviewPolicy.revisionOf(draft);

    if (id is! String ||
        project is! String ||
        draftId is! String ||
        revision == null) {
      return;
    }

    final access = PermissionRuntime.instance.cubit.state;

    bool allows(String key) => _can(key) && access.allows(key);

    bool isAllowed() =>
        mounted &&
        identical(access, PermissionRuntime.instance.cubit.state) &&
        identical(meeting, _meeting) &&
        _canReviewDraft(meeting, item, draft);

    final request = await Navigator.push<MeetingDraftReviewRequest>(
      context,
      MaterialPageRoute(
        builder: (_) => PermissionDetailBoundary(
          access: access,
          child: MeetingDraftEditorScreen(
            draft: draft,
            revision: revision,
            canEdit: MeetingDraftReviewPolicy.canSave(allows),
            canApprove: MeetingDraftReviewPolicy.canApprove(allows),
            isAllowed: isAllowed,
          ),
        ),
      ),
    );

    if (!mounted ||
        request == null ||
        !isAllowed() ||
        !MeetingDraftReviewPolicy.allowsRequest(request, allows)) {
      return;
    }

    final token = CancelToken();
    _draftReviewToken?.cancel();
    _draftReviewToken = token;

    final runtime = PermissionRuntime.instance.cubit;
    final subscription = runtime.stream.listen((_) {
      if (!identical(access, runtime.state)) {
        token.cancel('Meeting review access changed.');
      }
    });

    try {
      await _perform(() async {
        try {
          final updated = await _api.reviewDraft(
            id,
            draftId,
            projectKey: project,
            request: request,
            cancelToken: token,
          );

          if (!mounted ||
              !identical(access, PermissionRuntime.instance.cubit.state)) {
            return;
          }

          _show(updated, reset: false);

          ScaffoldMessenger.maybeOf(context)?.showSnackBar(
            SnackBar(
              content: Text(
                request.action == MeetingDraftAction.approve
                    ? 'Draft approved. It has not been published to Jira.'
                    : 'Draft changes saved.',
              ),
            ),
          );
        } on DioException catch (error) {
          final status = error.response?.statusCode;

          final uncertain =
              status == null ||
              status == 408 ||
              (status >= 500 && status <= 599);

          if (token.isCancelled) return;

          if (status != 409 && !uncertain) rethrow;

          // Reload only. Never replay the review mutation.
          if (!mounted ||
              !identical(access, PermissionRuntime.instance.cubit.state)) {
            return;
          }

          setState(() => _meeting = null);

          final latest = await _api.get(id);

          if (!mounted ||
              !identical(access, PermissionRuntime.instance.cubit.state)) {
            return;
          }

          if (latest['sourceId'] != id || latest['projectKey'] != project) {
            throw const FormatException('Unexpected refreshed meeting scope.');
          }

          _show(latest, reset: true);

          setState(() {
            _section = 'Jira drafts';
            _error =
                'The review outcome required verification. The meeting was refreshed. '
                'Review the latest revision before submitting again.';
          });
        }
      });
    } finally {
      await subscription.cancel();
      if (identical(_draftReviewToken, token)) {
        _draftReviewToken = null;
      }
    }
  }

  Future<void> _openPublication(
    Map<String, dynamic> meeting,
    Map<String, dynamic> item,
    Map<String, dynamic> draft,
  ) async {
    final runtime = PermissionRuntime.instance.cubit;
    final access = runtime.state;
    bool allowed() =>
        mounted &&
        identical(access, runtime.state) &&
        access.snapshot != null &&
        _can('Meetings.ReadApproved') &&
        _can('Meetings.PublishJiraTasks') &&
        MeetingPublicationRepository.canAccess(access.allows);
    if (_busy ||
        !allowed() ||
        !identical(meeting, _meeting) ||
        meeting['status'] != 'approved' ||
        !canInspectPublication(draft)) {
      return;
    }

    final id = meeting['sourceId'];
    final draftId = draft['id'];
    final projectKey = meeting['projectKey'];
    if (id is! String || draftId is! String || projectKey is! String) return;
    final revision = MeetingDraftReviewPolicy.revisionOf(draft);
    final key = draft['jiraKey'];
    final canPrepare =
        draft['status'] == 'approved' &&
        revision != null &&
        item['status'] == 'approved' &&
        item['needsReview'] == false &&
        draft['stale'] == false &&
        (key == null || (key is String && key.trim().isEmpty));

    await Navigator.push<void>(
      context,
      MaterialPageRoute(
        builder: (_) => PermissionDetailBoundary(
          access: access,
          child: MeetingPublicationScreen(
            meetingId: id,
            draftId: draftId,
            meetingProjectKey: projectKey,
            revision: revision,
            canPrepare: canPrepare,
            isAllowed: allowed,
            onMeetingReloaded: (latest) {
              if (!allowed() ||
                  latest['sourceId'] != id ||
                  latest['projectKey'] != projectKey) {
                return;
              }
              _show(latest, reset: false);
            },
          ),
        ),
      ),
    );
  }

  Widget _createForm(BuildContext context) => Form(
    key: _form,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DropdownButtonFormField<String>(
          initialValue: _project,
          isExpanded: true,
          decoration: InputDecoration(
            labelText: 'Project',
            prefixIcon: const Icon(Icons.folder_outlined),
            helperText: widget.savedNote != null && _projects.isEmpty
                ? 'No accessible project for this meeting.'
                : null,
          ),
          items: [
            for (final project in _projects)
              DropdownMenuItem(value: project.id, child: Text(project.name)),
          ],
          onChanged: _busy ? null : (value) => _project = value,
          validator: (value) => value == null ? 'Select a project' : null,
        ),
        const SizedBox(height: AppSpacing.lg),
        Text('Meeting type', style: Theme.of(context).textTheme.labelLarge),
        const SizedBox(height: AppSpacing.sm),
        Wrap(
          spacing: AppSpacing.sm,
          runSpacing: AppSpacing.xs,
          children: [
            for (final option in [
              if (_page == _MeetingPage.online)
                ('online', 'Online', Icons.videocam_outlined),
              if (_page == _MeetingPage.offline)
                ('offline', 'In person', Icons.groups_outlined),
              ('note', 'Notes', Icons.notes_rounded),
              ('pdf', 'PDF', Icons.picture_as_pdf_outlined),
            ])
              ChoiceChip(
                avatar: Icon(option.$3, size: 18),
                label: Text(option.$2),
                selected: _type == option.$1,
                onSelected: _busy
                    ? null
                    : (_) => setState(() {
                        _type = option.$1;
                        if (_type != 'pdf') {
                          _pdfBytes = null;
                          _pdfName = null;
                        }
                      }),
              ),
          ],
        ),
        TextButton(
          onPressed: _busy
              ? null
              : () async {
                  final date = await showDatePicker(
                    context: context,
                    initialDate: _date,
                    firstDate: DateTime(1900),
                    lastDate: DateTime(2100),
                  );
                  if (date != null && mounted) setState(() => _date = date);
                },
          child: Text(
            'Meeting date: ${MaterialLocalizations.of(context).formatCompactDate(_date)}',
          ),
        ),
        TextFormField(
          key: const PageStorageKey('meeting-analysis-title'),
          controller: _title,
          enabled: !_busy,
          maxLength: 300,
          decoration: const InputDecoration(labelText: 'Title'),
          validator: (value) =>
              value?.trim().isNotEmpty == true ? null : 'Enter a title',
        ),
        if (_type == 'pdf')
          MeetingPdfInput(
            kind: _pdfKind,
            fileName: _pdfName,
            busy: _busy,
            onChange: (kind) => setState(() => _pdfKind = kind),
            onPick: _pickPdf,
            onRemove: () => setState(() {
              _pdfBytes = null;
              _pdfName = null;
            }),
          )
        else
          TextFormField(
            key: const PageStorageKey('meeting-analysis-text'),
            controller: _text,
            enabled: !_busy,
            minLines: 4,
            maxLines: 10,
            maxLength: 400000,
            decoration: const InputDecoration(
              labelText: 'Transcript or notes',
              helperText:
                  'Emails and detected sensitive numbers are masked before AI analysis.',
              helperMaxLines: 3,
            ),
            validator: (value) => value?.trim().isNotEmpty == true
                ? null
                : 'Enter the meeting text',
          ),
        TextFormField(
          key: const PageStorageKey('meeting-analysis-glossary'),
          controller: _glossary,
          enabled: !_busy,
          maxLength: 4000,
          decoration: const InputDecoration(
            labelText: 'Glossary (optional)',
            helperText: 'Separate terms with commas',
          ),
          validator: (value) =>
              (value ?? '')
                      .split(',')
                      .where((term) => term.trim().isNotEmpty)
                      .length >
                  200
              ? 'Enter no more than 200 terms'
              : null,
        ),
        if (_upload case final upload?)
          MeetingPdfProgress(
            percent: _percent,
            onCancel: () => upload.cancel('Stopped by user'),
          ),
        FilledButton(
          onPressed: _busy ? null : _create,
          child: const Text('Analyze meeting'),
        ),
      ],
    ),
  );

  Widget _result(Map<String, dynamic> meeting) {
    final id = meeting['sourceId'] as String;
    final status = meeting['status'] as String;
    final canReview =
        status == 'pending_review' &&
        (_permissions?.containsAll({
              'Meetings.Approve',
              'Meetings.ReadPending',
            }) ??
            false);
    final items = meetingObjects(meeting['items']);
    final emptyReview =
        meeting['items'] is List && (meeting['items'] as List).isEmpty;
    final draftItems = items.where(
      (item) => meetingObjects(item['drafts']).isNotEmpty,
    );
    final closesReview = items
        .where((i) => i['status'] == 'pending')
        .every((i) => _approve.contains(i['id']) || _remove.contains(i['id']));
    final needsDraftDecision =
        canReview &&
        closesReview &&
        draftItems.any(
          (item) =>
              !_remove.contains(item['id']) &&
              meetingObjects(item['drafts']).any(
                (d) =>
                    d['status'] == 'pending' &&
                    !_approve.contains(d['id']) &&
                    !_remove.contains(d['id']),
              ),
        );
    final historyItems = items.where(
      (item) =>
          meetingObjects(item['relatedEarlier']).isNotEmpty ||
          meetingObjects(item['answeredBy']).isNotEmpty,
    );
    final hasChanges =
        _approve.isNotEmpty ||
        _remove.isNotEmpty ||
        _links.values.any((keys) => keys.isNotEmpty);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 16),
        Text(
          meeting['title']?.toString() ?? 'Meeting',
          style: Theme.of(context).textTheme.titleLarge,
        ),
        if (meeting['sourceType'] == 'pdf') MeetingPdfSummary(meeting),
        if (meeting['hasOriginalPdf'] == true)
          Wrap(
            children: [
              TextButton.icon(
                onPressed: () => _showPage(1),
                icon: const Icon(Icons.picture_as_pdf_outlined),
                label: const Text('View original PDF'),
              ),
              TextButton.icon(
                onPressed: _busy
                    ? null
                    : () => _downloadPdf(id, original: true),
                icon: const Icon(Icons.download_outlined),
                label: const Text('Save original'),
              ),
            ],
          ),
        Semantics(
          liveRegion: true,
          child: Text(switch (status) {
            'processing' => 'Processing',
            'pending_review' => 'Pending review',
            'approved' => 'Approved',
            'failed' => 'Failed',
            _ => status,
          }),
        ),
        SelectableText('Meeting ID: $id'),
        for (final field in ['error', 'analysisError'])
          if (meeting[field] case final text?) SelectableText(text.toString()),
        if (meeting['linkedSourceId'] case final String originalId)
          TextButton.icon(
            icon: const Icon(Icons.link),
            label: const Text('Open original meeting'),
            onPressed: _busy ? null : () => _open(originalId),
          ),
        if (status == 'approved' && _canCreate)
          ListTile(
            leading: const Icon(Icons.note_alt_outlined),
            title: const Text('Add a correction'),
            subtitle: const Text(
              'Something changed or was wrong? It is analyzed as a note linked to this meeting.',
            ),
            onTap: _busy ? null : () => _addCorrection(meeting),
          ),
        if (status == 'failed')
          ListTile(
            leading: const Icon(Icons.info_outline),
            title: const Text('Analysis failed'),
            subtitle: Text(
              _canCreate
                  ? 'Retry reads the same text again; nothing needs to be uploaded.'
                  : 'Ask someone who can create meetings to retry it.',
            ),
            trailing: _canCreate
                ? FilledButton(
                    onPressed: _busy ? null : () => _retry(id),
                    child: const Text('Retry analysis'),
                  )
                : null,
          ),
        if (_can('Meetings.Delete') && status != 'processing')
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: TextButton.icon(
              icon: const Icon(Icons.delete_outline),
              label: const Text('Delete meeting'),
              onPressed: _busy ? null : () => _delete(id),
            ),
          ),
        if (status == 'pending_review' || status == 'approved')
          Wrap(
            spacing: 8,
            children: [
              OutlinedButton(
                onPressed: _busy ? null : () => _openDocument(id, status),
                child: const Text('Meeting document'),
              ),
              if (status == 'approved' &&
                  (_permissions?.containsAll({
                        'Meetings.ReadApproved',
                        'Meetings.ExportPdf',
                      }) ??
                      false))
                OutlinedButton.icon(
                  onPressed: _busy ? null : () => _downloadPdf(id),
                  icon: const Icon(Icons.download),
                  label: const Text('Requirements PDF'),
                ),
            ],
          ),
        if (status == 'pending_review' || status == 'approved') ...[
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              for (final section in [
                'Overview',
                'Review items',
                'Project history',
                'Jira drafts',
              ])
                ChoiceChip(
                  label: Text(switch (section) {
                    'Review items' => 'Review items (${items.length})',
                    'Jira drafts' =>
                      'Jira drafts (${draftItems.fold<int>(0, (n, i) => n + meetingObjects(i['drafts']).length)})',
                    _ => section,
                  }),
                  selected: _section == section,
                  onSelected: (_) => setState(() => _section = section),
                ),
            ],
          ),
          if (_section == 'Overview') ...[
            if (meeting['summary'] case final String summary)
              SelectableText(summary),
            MeetingAnalysisOverview(meeting: meeting),
            if (meeting['notes'] case final String notes)
              ExpansionTile(
                title: const Text('Full meeting notes'),
                children: [SelectableText(notes)],
              ),
          ],
          if (_section == 'Review items') ...[
            if (emptyReview)
              const Text('No items were extracted from this meeting.'),
            LayoutBuilder(
              builder: (context, constraints) {
                final cards = Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: _items(items, canReview),
                );
                final summary = meeting['summary'];
                if (summary is! String || summary.isEmpty) return cards;
                final overview = Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Summary',
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                        SelectableText(summary),
                        if (draftItems.isNotEmpty)
                          TextButton(
                            onPressed: () =>
                                setState(() => _section = 'Jira drafts'),
                            child: const Text('Review Jira drafts'),
                          ),
                      ],
                    ),
                  ),
                );
                if (constraints.maxWidth < 760) {
                  return Column(children: [overview, cards]);
                }
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(flex: 2, child: cards),
                    const SizedBox(width: 16),
                    Expanded(child: overview),
                  ],
                );
              },
            ),
          ],
          if (_section == 'Project history') ...[
            if (historyItems.isEmpty)
              const Text(
                'No earlier meetings or answers are linked to these items.',
              ),
            if (GoRouter.maybeOf(context) != null &&
                _permissions!.contains('Meetings.ReadApproved'))
              TextButton.icon(
                icon: const Icon(Icons.forum_outlined),
                label: const Text('Ask about project requirements'),
                onPressed: () => context.push(AppRoutes.chat),
              ),
            for (final item in historyItems) ...[
              Text(
                item['text'].toString(),
                style: Theme.of(context).textTheme.titleSmall,
              ),
              MeetingItemHistory(item: item),
            ],
          ],
          if (_section == 'Jira drafts') ...[
            if (draftItems.isEmpty)
              const Text('This meeting has no Jira drafts.'),
            for (final item in draftItems) ...[
              Text(
                item['text'].toString(),
                style: Theme.of(context).textTheme.titleSmall,
              ),
              MeetingItemDrafts(item: item),
              for (final draft in meetingObjects(item['drafts']))
                if (canReview &&
                    draft['status'] == 'pending' &&
                    draft['id'] is String &&
                    !_remove.contains(item['id']))
                  Wrap(
                    spacing: 8,
                    children: [
                      for (final approve in [true, false])
                        FilterChip(
                          label: Text(
                            '${approve ? 'Approve' : 'Remove'} draft: ${draft['title']}',
                          ),
                          selected: (approve ? _approve : _remove).contains(
                            draft['id'],
                          ),
                          onSelected: _busy
                              ? null
                              : (selected) => setState(() {
                                  final id = draft['id'] as String;
                                  _approve.remove(id);
                                  _remove.remove(id);
                                  if (selected) {
                                    (approve ? _approve : _remove).add(id);
                                  }
                                }),
                        ),
                    ],
                  )
                else if (_canReviewDraft(meeting, item, draft))
                  Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: OutlinedButton.icon(
                      icon: const Icon(Icons.rate_review_outlined),
                      label: const Text('Review draft'),
                      onPressed: () => _reviewDraft(meeting, item, draft),
                    ),
                  )
                else if (status == 'approved' && canInspectPublication(draft))
                  Align(
                    alignment: AlignmentDirectional.centerStart,
                    child:
                        !_can('Meetings.PublishJiraTasks') ||
                            !_can('Meetings.ReadApproved')
                        ? const Text(
                            'Publishing requires permission to read approved meetings and publish Jira tasks.',
                          )
                        : OutlinedButton.icon(
                            icon: const Icon(Icons.fact_check_outlined),
                            label: Text(
                              draft['status'] == 'published'
                                  ? 'View publication status'
                                  : 'Review publication',
                            ),
                            onPressed:
                                _busy ||
                                    !MeetingPublicationRepository.canAccess(
                                      PermissionRuntime.instance.cubit.allows,
                                    )
                                ? null
                                : () => _openPublication(meeting, item, draft),
                          ),
                  )
                else if (draft['jiraKey'] == null && status == 'approved')
                  const Text(
                    'This draft is not currently available for review or publication.',
                  ),
            ],
          ],
        ],
        if (needsDraftDecision)
          TextButton(
            onPressed: () => setState(() => _section = 'Jira drafts'),
            child: const Text(
              'Review pending Jira drafts before closing this meeting',
            ),
          ),
        if (canReview &&
            (_section == 'Review items' || hasChanges || emptyReview))
          FilledButton(
            onPressed:
                _busy || needsDraftDecision || (!hasChanges && !emptyReview)
                ? null
                : () => _review(id),
            child: Text(
              emptyReview ? 'Approve meeting without items' : 'Submit review',
            ),
          ),
        if (_error != null)
          TextButton(
            onPressed: _busy ? null : () => _open(id, reset: false),
            child: const Text('Refresh meeting'),
          ),
      ],
    );
  }

  bool _isProposal(Map<String, dynamic> item) =>
      (item['text'] as String? ?? '').startsWith('Proposed: ');

  List<Widget> _items(List<Map<String, dynamic>> items, bool canReview) {
    final proposals = items.where(_isProposal);
    final other = items.where((item) => !_isProposal(item));
    return [
      if (proposals.isNotEmpty) ...[
        Text(
          'Proposals to review',
          style: Theme.of(context).textTheme.titleMedium,
        ),
        const Text(
          'Review proposals before treating them as agreed requirements.',
        ),
        for (final item in proposals) _item(item, canReview),
      ],
      if (other.isNotEmpty) ...[
        Text(
          'Extracted insights',
          style: Theme.of(context).textTheme.titleMedium,
        ),
        for (final item in other) _item(item, canReview),
      ],
    ];
  }

  void _showPage(int number) {
    final meeting = _meeting!;
    final id = meeting['sourceId'] as String;
    showDialog<void>(
      context: context,
      builder: (_) => OriginalPdfPage(
        initial: number,
        count: meeting['pageCount'] as int? ?? number,
        load: (page) => _api.originalPage(id, page),
      ),
    );
  }

  Widget _item(Map<String, dynamic> item, bool canReview) {
    final id = item['id'] as String;
    final pending = canReview && item['status'] == 'pending';
    final pages = (item['evidencePages'] as List? ?? const []).join(', ');
    final lines = (item['evidenceLines'] as List? ?? const []).join(', ');
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text('${item['type']} · ${item['status']}'),
                if (item['relation'] == 'conflict')
                  const Chip(
                    avatar: Icon(Icons.compare_arrows),
                    label: Text('Conflict'),
                  ),
              ],
            ),
            SelectableText(item['text'].toString()),
            if (item['evidence'] case final evidence?)
              SelectableText(evidence.toString()),
            if (pages.isNotEmpty && _meeting?['hasOriginalPdf'] != true)
              Text('PDF pages: $pages'),
            if (pages.isNotEmpty && _meeting?['hasOriginalPdf'] == true)
              Wrap(
                children: [
                  for (final n
                      in (item['evidencePages'] as List).whereType<int>())
                    TextButton.icon(
                      onPressed: () => _showPage(n),
                      icon: const Icon(Icons.find_in_page_outlined),
                      label: Text('View page $n'),
                    ),
                ],
              ),
            if (lines.isNotEmpty) Text('Evidence lines: $lines'),
            if (item['owner'] case final owner?) Text('Owner: $owner'),
            if (item['due'] case final due?) Text('Due: $due'),
            for (final key in (item['jiraLinks'] as List? ?? const []))
              Text('Jira: $key'),
            MeetingAnalysisItemDetails(item: item),
            if (pending)
              Wrap(
                spacing: 8,
                children: [
                  FilterChip(
                    label: const Text('Approve'),
                    selected: _approve.contains(id),
                    onSelected: _busy
                        ? null
                        : (selected) => setState(() {
                            if (selected) {
                              _approve.add(id);
                              _remove.remove(id);
                            } else {
                              _approve.remove(id);
                            }
                          }),
                  ),
                  FilterChip(
                    label: const Text('Remove'),
                    selected: _remove.contains(id),
                    onSelected: _busy
                        ? null
                        : (selected) => setState(() {
                            if (selected) {
                              _remove.add(id);
                              _approve.remove(id);
                              _links.remove(id);
                            } else {
                              _remove.remove(id);
                            }
                          }),
                  ),
                  for (final suggestion
                      in (item['suggestedLinks'] as List? ?? const []))
                    if (suggestion is Map && suggestion['key'] is String)
                      _link(id, suggestion['key'] as String),
                ],
              ),
          ],
        ),
      ),
    );
  }

  Widget _link(String id, String key) => FilterChip(
    label: Text('Link $key'),
    selected: _links[id]?.contains(key) ?? false,
    onSelected: _busy || _remove.contains(id)
        ? null
        : (selected) => setState(() {
            if (selected) {
              (_links[id] ??= {}).add(key);
            } else {
              _links[id]?.remove(key);
            }
          }),
  );
}
