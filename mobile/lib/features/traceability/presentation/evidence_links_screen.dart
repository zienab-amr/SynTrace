import 'package:syntrace/shared/widgets/layouts/app_page_scaffold.dart';
import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';
import 'package:syntrace/core/permissions/permission_detail_boundary.dart';
import 'package:syntrace/core/permissions/permission_runtime.dart';
import '../data/traceability_repository.dart';

class EvidenceLinksScreen extends StatefulWidget {
  final String projectId, requirementId;
  const EvidenceLinksScreen({
    super.key,
    required this.projectId,
    required this.requirementId,
  });
  @override
  State<EvidenceLinksScreen> createState() => _EvidenceLinksScreenState();
}

class _EvidenceLinksScreenState extends State<EvidenceLinksScreen> {
  final _repo = TraceabilityRepository();
  final _token = CancelToken();
  late final _access = PermissionRuntime.instance.cubit.state;
  final _rows = <Map<String, dynamic>>[];
  String _mode = 'jira-links';
  String _kind = 'commit';
  String? _evidence, _error;
  int? _next = 0;
  bool _busy = false;
  bool _candidate = false;
  bool _hierarchy = false;
  Map<String, dynamic>? _tree;
  String get _base =>
      TraceabilityRepository.requirementPath(widget.requirementId);
  bool get _jira => _mode == 'jira-links';
  bool get _canJira => TraceabilityRepository.canReadJira(_access.allows);
  bool get _canGitHub => TraceabilityRepository.canReadGitHub(_access.allows);
  bool get _canEdit =>
      _access.allows('Requirements.Edit') &&
      _access.allows('Requirements.Approve');
  bool _read(bool Function(String) allows) => _jira
      ? TraceabilityRepository.canReadJira(allows)
      : TraceabilityRepository.canReadGitHub(allows);
  bool _write(bool Function(String) allows) =>
      _read(allows) &&
      allows('Requirements.Edit') &&
      allows('Requirements.Approve');
  bool get _valid =>
      mounted &&
      identical(_access, PermissionRuntime.instance.cubit.state) &&
      !_token.isCancelled;
  List<String> get _kinds => [
    if (_access.allows('GitHub.ReadActivity')) ...['commit', 'pull_request'],
    if (_access.allows('GitHub.ReadCode')) 'file',
  ];
  @override
  void initState() {
    super.initState();
    if (!_canJira) _mode = 'github-links';
    if (_kinds.isNotEmpty) _kind = _kinds.first;
    _load(reset: true);
  }

  @override
  void dispose() {
    _token.cancel();
    super.dispose();
  }

  Future<Map<String, dynamic>> _request(
    String path, {
    Map<String, dynamic> query = const {},
    Map<String, dynamic>? body,
    bool delete = false,
  }) => _repo.request(
    path,
    widget.projectId,
    _token,
    query: query,
    body: body,
    delete: delete,
    permitted: body != null || delete ? _write : _read,
  );
  Future<void> _load({bool reset = false}) async {
    if (_busy || !_valid || (!reset && _next == null)) return;
    setState(() {
      _busy = true;
      _error = null;
      if (reset) {
        _rows.clear();
        _next = 0;
        _tree = null;
        _evidence = null;
      }
    });
    try {
      if (reset) {
        final detail = await _repo.request(_base, widget.projectId, _token);
        final id = detail['evidenceId'];
        if (id is! String || id.isEmpty) {
          throw const FormatException('Missing evidence ID');
        }
        if (!_valid) return;
        _evidence = id;
      }
      if (_hierarchy) {
        final tree = await _request(
          '$_base/jira-hierarchy',
          query: {'depth': 3, 'limit': 100},
        );
        if (!_valid) return;
        if (tree['evidenceId'] != _evidence) {
          throw const TraceabilityFailure(
            'Requirement changed. Refresh and review.',
            409,
          );
        }
        setState(() {
          _tree = tree;
          _next = null;
        });
      } else {
        final path = _candidate ? 'github-candidates' : _mode;
        final json = await _request(
          '$_base/$path',
          query: {'offset': _next, 'limit': 30, if (_candidate) 'kind': _kind},
        );
        if (!_valid) return;
        if (_candidate && json['evidenceId'] != _evidence) {
          throw const TraceabilityFailure(
            'Requirement changed. Refresh and review.',
            409,
          );
        }
        final page = TraceabilityPage.fromJson(json);
        setState(() {
          _rows.addAll(page.items);
          _next = page.nextOffset;
        });
      }
    } catch (e) {
      _fail(e);
    } finally {
      if (_valid) setState(() => _busy = false);
    }
  }

  void _fail(Object e) {
    if (!_valid) return;
    setState(() {
      _rows.clear();
      _tree = null;
      _evidence = null;
      _next = 0;
      _error = e is TraceabilityFailure
          ? e.message
          : 'Unable to load or update evidence.';
    });
  }

  Future<bool> _confirm(String message) async =>
      (await showDialog<bool>(
        context: context,
        builder: (context) => PermissionDetailBoundary(
          access: _access,
          child: AlertDialog(
            title: const Text('Confirm evidence change'),
            content: Text(message),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('Confirm'),
              ),
            ],
          ),
        ),
      )) ??
      false;
  Future<void> _mutate({Map<String, dynamic>? body, String? linkId}) async {
    final evidence = _evidence;
    if (!_valid || _busy || evidence == null || !_write(_access.allows)) return;
    setState(() => _busy = true);
    var succeeded = false;
    try {
      await _request(
        '$_base/$_mode${linkId == null ? '' : '/${Uri.encodeComponent(linkId)}'}',
        body: body == null ? null : {...body, 'expectedEvidenceId': evidence},
        delete: linkId != null,
        query: {if (linkId != null) 'expectedEvidenceId': evidence},
      );
      if (!_valid) return;
      succeeded = true;
      _candidate = false;
    } catch (e) {
      _fail(e);
    } finally {
      if (_valid) setState(() => _busy = false);
    }
    if (succeeded && _valid) await _load(reset: true);
  }

  Future<void> _addJira() async {
    var key = '';
    final result = await showDialog<String>(
      context: context,
      builder: (context) => PermissionDetailBoundary(
        access: _access,
        child: AlertDialog(
          title: const Text('Link Jira issue'),
          content: TextField(
            maxLength: 64,
            onChanged: (v) => key = v.trim(),
            decoration: const InputDecoration(labelText: 'Issue key'),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, key),
              child: const Text('Link'),
            ),
          ],
        ),
      ),
    );
    if (!_valid || result == null || result.isEmpty) return;
    await _mutate(body: {'issueKey': result});
  }

  Future<void> _select(Map<String, dynamic> row) async {
    final binding = row['bindingId'],
        kind = row['kind'],
        entity = row['entityId'],
        version = row['sourceVersion'];
    if (binding is! String ||
        kind is! String ||
        entity is! String ||
        version is! int ||
        version <= 0) {
      _fail(const FormatException('Invalid candidate'));
      return;
    }
    if (await _confirm(
          'Link ${row['label'] ?? entity} to this requirement revision?',
        ) &&
        _valid) {
      await _mutate(
        body: {
          'bindingId': binding,
          'kind': kind,
          'entityId': entity,
          'expectedGitHubSourceVersion': version,
        },
      );
    }
  }

  Future<void> _remove(Map<String, dynamic> row) async {
    final id = row['linkId'] ?? row['id'];
    if (id is! String || id.isEmpty) {
      _fail(const FormatException('Missing link ID'));
      return;
    }
    if (await _confirm('Remove this evidence link?') && _valid) {
      await _mutate(linkId: id);
    }
  }

  void _switch(String mode, {bool candidates = false, bool hierarchy = false}) {
    if (_busy) return;
    setState(() {
      _mode = mode;
      _candidate = candidates;
      _hierarchy = hierarchy;
    });
    _load(reset: true);
  }

  @override
  Widget build(BuildContext context) => WorkspaceDetailScaffold(
    appBar: AppBar(title: const Text('Evidence links')),
    body: PermissionDetailBoundary(
      access: _access,
      child: Column(
        children: [
          Wrap(
            spacing: 8,
            children: [
              if (_canJira)
                TextButton(
                  onPressed: _busy ? null : () => _switch('jira-links'),
                  child: const Text('Jira links'),
                ),
              if (_canGitHub)
                TextButton(
                  onPressed: _busy ? null : () => _switch('github-links'),
                  child: const Text('GitHub links'),
                ),
              if (_canJira)
                TextButton(
                  onPressed: _busy
                      ? null
                      : () => _switch('jira-links', hierarchy: true),
                  child: const Text('Jira hierarchy'),
                ),
            ],
          ),
          if (_candidate)
            Wrap(
              spacing: 8,
              children: [
                for (final kind in _kinds)
                  ChoiceChip(
                    label: Text(kind),
                    selected: kind == _kind,
                    onSelected: _busy
                        ? null
                        : (_) {
                            setState(() => _kind = kind);
                            _load(reset: true);
                          },
                  ),
              ],
            ),
          if (!_candidate &&
              !_hierarchy &&
              _canEdit &&
              _evidence != null &&
              _error == null)
            FilledButton(
              onPressed: _busy
                  ? null
                  : _jira
                  ? _addJira
                  : () => _switch('github-links', candidates: true),
              child: Text(_jira ? 'Link Jira issue' : 'Select GitHub evidence'),
            ),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                if (_error != null) Text(_error!),
                if (_tree != null) ...[
                  Text('Hierarchy: ${_tree!['state']}'),
                  if (_tree!['limited'] == true) const Text('Limited results'),
                  for (final node in (_tree!['nodes'] as List? ?? []))
                    Card(
                      child: ListTile(
                        title: Text(
                          '${node['issueKey'] ?? node['key'] ?? node['id']}',
                        ),
                        subtitle: Text(
                          '${node['summary'] ?? ''}\n${node['parentState'] ?? ''} ${node['linkState'] ?? ''}',
                        ),
                      ),
                    ),
                  for (final edge in (_tree!['edges'] as List? ?? []))
                    Text(
                      '${edge['parentId'] ?? edge['sourceId']} → ${edge['childId'] ?? edge['targetId']}',
                    ),
                ],
                for (final row in _rows)
                  Card(
                    child: ListTile(
                      title: Text(
                        '${row['issueKey'] ?? row['label'] ?? row['entityId'] ?? 'Evidence'}',
                      ),
                      subtitle: Text(
                        [
                          row['summary'],
                          row['repositoryFullName'] ?? row['repositoryName'],
                          row['kind'],
                          row['linkState'] ?? row['state'],
                          row['status'],
                          if (row['sourceVersion'] != null)
                            'Version ${row['sourceVersion']}',
                        ].where((x) => x != null).join('\n'),
                      ),
                      onTap: _candidate && !_busy && _canEdit
                          ? () => _select(row)
                          : null,
                      trailing: !_candidate && _canEdit
                          ? IconButton(
                              tooltip: 'Remove link',
                              onPressed: _busy ? null : () => _remove(row),
                              icon: const Icon(Icons.link_off),
                            )
                          : null,
                    ),
                  ),
                if (_busy)
                  const Center(child: CircularProgressIndicator())
                else if (_error != null)
                  TextButton(
                    onPressed: () => _load(reset: true),
                    child: const Text('Refresh and review'),
                  )
                else if (_next != null)
                  TextButton(onPressed: _load, child: const Text('Load more'))
                else if (_rows.isEmpty && _tree == null)
                  const Text('No visible records.'),
              ],
            ),
          ),
        ],
      ),
    ),
  );
}
