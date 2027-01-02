import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:syntrace/shared/widgets/design_system/workspace_motion.dart';
import 'package:syntrace/core/permissions/permission_runtime.dart';
import 'package:syntrace/core/permissions/permission_state.dart';
import 'package:syntrace/features/meetings/data/models/knowledge_source_model.dart';

import '../../../data/knowledge/project_knowledge_policy.dart';
import '../../../data/knowledge/project_knowledge_repository.dart';
import '../details/project_team_notes_section.dart';
import 'knowledge_source_form.dart';
import 'knowledge_source_detail.dart';

class ProjectKnowledgeSection extends StatefulWidget {
  const ProjectKnowledgeSection({
    super.key,
    required this.projectId,
    required this.clientId,
    this.onRefreshClients,
    this.includeMeetingNotes = false,
  });
  final bool includeMeetingNotes;
  final String? projectId;
  final String clientId;
  final Future<bool> Function()? onRefreshClients;
  @override
  State<ProjectKnowledgeSection> createState() =>
      _ProjectKnowledgeSectionState();
}

class _ProjectKnowledgeSectionState extends State<ProjectKnowledgeSection> {
  KnowledgeSourceKind _selected = KnowledgeSourceKind.documentation;
  @override
  Widget build(BuildContext context) {
    final cubit = PermissionRuntime.instance.cubit;
    return StreamBuilder<PermissionState>(
      stream: cubit.stream,
      initialData: cubit.state,
      builder: (context, _) {
        final access = cubit.state;
        final kinds =
            [
                  KnowledgeSourceKind.documentation,
                  KnowledgeSourceKind.requirements,
                ]
                .where(
                  (kind) => ProjectKnowledgePolicy.canRead(
                    kind,
                    access.allows,
                    unlinked: widget.projectId == null,
                    isCompanyAdmin: access.isCompanyManager,
                  ),
                )
                .toList();
        if (widget.includeMeetingNotes && widget.projectId != null &&
            access.allows('Projects.Read') &&
            (access.allows('Meetings.ReadPending') ||
             access.allows('Meetings.ReadApproved'))) {
          kinds.add(KnowledgeSourceKind.meetingNotes);
        }
        if (access.snapshot == null || kinds.isEmpty) {
          return const Center(
            child: Text(
              'Knowledge access is restricted.',
              textAlign: TextAlign.center,
            ),
          );
        }
        final selected = kinds.contains(_selected) ? _selected : kinds.first;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                spacing: 8,
                children: [
                  for (final kind in kinds)
                    ChoiceChip(
                      label: Text(kind == KnowledgeSourceKind.meetingNotes
                          ? 'Meeting notes' : kind.value),
                      labelStyle: const TextStyle(fontSize: 12),
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      selected: selected == kind,
                      onSelected: (_) => setState(() => _selected = kind),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 4),
            Expanded(
              child: selected == KnowledgeSourceKind.meetingNotes
                  ? ProjectTeamNotesSection(
                      projectId: widget.projectId!,
                      publishedOnly: !access.allows('Meetings.ReadPending'),
                    )
                  : _KnowledgeContent(
                    key: ValueKey((
                      access,
                      selected,
                      widget.projectId,
                      widget.clientId,
                    )),
                    projectId: widget.projectId,
                    clientId: widget.clientId,
                    kind: selected,
                    access: access,
                    onRefreshClients: widget.onRefreshClients,
                  ),
            ),
          ],
        );
      },
    );
  }
}

class _KnowledgeContent extends StatefulWidget {
  const _KnowledgeContent({
    super.key,
    required this.projectId,
    required this.clientId,
    required this.kind,
    required this.access,
    this.onRefreshClients,
  });
  final String? projectId;
  final String clientId;
  final KnowledgeSourceKind kind;
  final PermissionState access;
  final Future<bool> Function()? onRefreshClients;
  @override
  State<_KnowledgeContent> createState() => _KnowledgeContentState();
}

class _KnowledgeContentState extends State<_KnowledgeContent> {
  static const _pageSize = 30;
  late final _repository = ProjectKnowledgeRepository(
    projectId: widget.projectId,
    clientId: widget.clientId,
    kind: widget.kind,
    access: widget.access,
  );
  List<KnowledgeSourceSummary> _items = [];
  KnowledgeSourceDetails? _details;
  bool _editing = false;
  bool _busy = false;
  bool _refreshing = false;
  bool _more = false;
  int _offset = 0;
  String? _error;
  KnowledgeSourceStatus? _status;

  bool get _valid => mounted && _repository.isCurrent;
  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    _repository.dispose();
    super.dispose();
  }

  void _loseAccess(String message) {
    if (!_valid) return;
    setState(() {
      _items = [];
      _details = null;
      _editing = false;
      _more = false;
      _offset = 0;
      _error = message;
    });
  }

  void _handleError(Object error) {
    if (!_valid) return;
    if (knowledgeAccessLost(error)) {
      _loseAccess(knowledgeError(error));
    } else {
      setState(() => _error = knowledgeError(error));
    }
  }

  Future<void> _load({bool append = false}) async {
    if (_busy || !_valid) return;
    setState(() {
      _busy = true;
      _error = null;
      _details = null;
      _editing = false;
      if (!append) {
        _items = [];
        _offset = 0;
        _more = false;
      }
    });
    try {
      final page = await _repository.list(
        skip: _offset,
        take: _pageSize,
        status: _status,
      );
      if (!_valid) return;
      setState(() {
        _offset += page.rawCount;
        _items = {
          for (final item in [..._items, ...page.items]) item.id: item,
        }.values.toList();
        _more = page.rawCount == _pageSize;
      });
    } catch (e) {
      _handleError(e);
    } finally {
      if (_valid) setState(() => _busy = false);
    }
  }

  Future<void> _refresh() async {
    if (_busy || _refreshing || !_valid) return;
    setState(() => _refreshing = true);
    try {
      final refreshClients = widget.onRefreshClients;
      if (refreshClients != null && !await refreshClients()) return;
      if (_valid) await _load();
    } finally {
      if (_valid) setState(() => _refreshing = false);
    }
  }

  Future<void> _open(KnowledgeSourceSummary source) async {
    if (_busy || _refreshing || !_valid) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final detail = await _repository.read(source);
      if (_valid) setState(() => _details = detail);
    } catch (e) {
      _handleError(e);
    } finally {
      if (_valid) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!_repository.isCurrent) {
      return const Center(child: Text('Access changed.'));
    }
    if (_editing) {
      return SingleChildScrollView(
        child: KnowledgeSourceForm(
          repository: _repository,
          previous: _details,
          onAccessLost: _loseAccess,
          onSaved: () => unawaited(_load()),
          onCancel: () => setState(() => _editing = false),
        ),
      );
    }
    if (_details != null) {
      return SingleChildScrollView(
        child: KnowledgeSourceDetail(
          repository: _repository,
          details: _details!,
          onAccessLost: _loseAccess,
          onBack: () => unawaited(_load()),
          onEdit: () => setState(() => _editing = true),
          onChanged: () => unawaited(_load()),
        ),
      );
    }
    final compact = MediaQuery.sizeOf(context).width <= 760;
    return RefreshIndicator(
      onRefresh: _refresh,
      child: CustomScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        slivers: [
          SliverToBoxAdapter(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    if (ProjectKnowledgePolicy.canCreate(
                      widget.kind,
                      widget.access.allows,
                      unlinked: widget.projectId == null,
                      isCompanyAdmin: widget.access.isCompanyManager,
                    ))
                      FilledButton.icon(
                        onPressed: (_busy || _refreshing)
                            ? null
                            : () => setState(() => _editing = true),
                        style: FilledButton.styleFrom(
                          minimumSize: const Size(0, 40),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 8,
                          ),
                        ),
                        icon: const Icon(Icons.add, size: 17),
                        label: const Text('New source'),
                      ),
                    if (!compact)
                      OutlinedButton.icon(
                        onPressed: (_busy || _refreshing)
                            ? null
                            : () => unawaited(_refresh()),
                        icon: const Icon(Icons.refresh),
                        label: const Text('Refresh'),
                      ),
                    ChoiceChip(
                      label: const Text('All accessible'),
                      labelStyle: const TextStyle(fontSize: 12),
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      selected: _status == null,
                      onSelected: (_busy || _refreshing)
                          ? null
                          : (_) {
                              setState(() => _status = null);
                              unawaited(_load());
                            },
                    ),
                    if (widget.access.allows('${widget.kind.value}.ReadApproved'))
                      ChoiceChip(
                        label: const Text('Published'),
                        labelStyle: const TextStyle(fontSize: 12),
                        padding: const EdgeInsets.symmetric(horizontal: 4),
                        selected: _status == KnowledgeSourceStatus.published,
                        onSelected: (_busy || _refreshing)
                            ? null
                            : (_) {
                                setState(
                                  () => _status = KnowledgeSourceStatus.published,
                                );
                                unawaited(_load());
                              },
                      ),
                  ],
                ),
                if (_busy) const LinearProgressIndicator(),
                if (_error != null)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Text(_error!),
                  ),
              ],
            ),
          ),
          if (_items.isEmpty)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 24),
                child: Text(
                  _busy
                      ? 'Loading sources…'
                      : _error != null
                      ? 'Sources unavailable'
                      : _more
                      ? 'No matching sources on this page.'
                      : 'No accessible sources.',
                  textAlign: TextAlign.center,
                ),
              ),
            ),
          SliverList.builder(
            itemCount: _items.length,
            itemBuilder: (context, index) {
              final item = _items[index];
              return WorkspaceArrival(
                index: index,
                child: Card(
                  child: ListTile(
                    dense: compact,
                    contentPadding: const EdgeInsets.symmetric(horizontal: 10),
                    leading: const Icon(Icons.description_outlined),
                    title: Text(item.title, maxLines: 2, overflow: TextOverflow.ellipsis),
                    subtitle: Text('v${item.version} · ${item.status.label}'),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: (_busy || _refreshing)
                        ? null
                        : () => unawaited(_open(item)),
                  ),
                ),
              );
            },
          ),
          if (_more)
            SliverToBoxAdapter(
              child: TextButton(
                onPressed: (_busy || _refreshing)
                    ? null
                    : () => unawaited(_load(append: true)),
                child: const Text('Load more'),
              ),
            ),
        ],
      ),
    );
  }
}
