import 'package:syntrace/shared/widgets/layouts/app_page_scaffold.dart';
import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';
import 'package:syntrace/core/permissions/permission_detail_boundary.dart';
import 'package:syntrace/core/permissions/permission_runtime.dart';
import '../data/traceability_repository.dart';

class TestingEvidenceScreen extends StatefulWidget {
  final String projectId, requirementId;
  const TestingEvidenceScreen({
    super.key,
    required this.projectId,
    required this.requirementId,
  });
  @override
  State<TestingEvidenceScreen> createState() => _TestingEvidenceScreenState();
}

class _TestingEvidenceScreenState extends State<TestingEvidenceScreen> {
  final _repo = TraceabilityRepository();
  final _token = CancelToken();
  late final _access = PermissionRuntime.instance.cubit.state;
  final _rows = <Map<String, dynamic>>[];
  String? _evidence, _error, _caseId;
  bool _defects = false, _busy = false, _currentCase = false;
  int? _next = 0;
  String get _base =>
      TraceabilityRepository.requirementPath(widget.requirementId);
  String get _path =>
      '$_base/${_defects
          ? 'defects'
          : _caseId == null
          ? 'test-cases'
          : 'test-cases/${Uri.encodeComponent(_caseId!)}/executions'}';
  bool get _valid =>
      mounted &&
      !_token.isCancelled &&
      identical(_access, PermissionRuntime.instance.cubit.state);
  bool _read(bool Function(String) allows) => _defects
      ? TraceabilityRepository.canReadJira(allows)
      : TraceabilityRepository.canRead(allows);
  bool _write(bool Function(String) allows) =>
      _read(allows) &&
      allows('Requirements.Edit') &&
      allows('Requirements.Approve');
  bool get _edit => _write(_access.allows);
  @override
  void initState() {
    super.initState();
    _load(reset: true);
  }

  @override
  void dispose() {
    _token.cancel();
    super.dispose();
  }

  void _fail(Object e) {
    if (_valid) {
      setState(() {
        _rows.clear();
        _evidence = null;
        _next = 0;
        _error = e is TraceabilityFailure
            ? e.message
            : 'Unable to read or update testing evidence.';
      });
    }
  }

  Future<void> _load({bool reset = false}) async {
    if (!_valid || _busy || (!reset && _next == null)) return;
    setState(() {
      _busy = true;
      _error = null;
      if (reset) {
        _rows.clear();
        _next = 0;
        _evidence = null;
      }
    });
    try {
      final detail = await _repo.request(_base, widget.projectId, _token);
      final evidence = detail['evidenceId'];
      if (evidence is! String || evidence.isEmpty) {
        throw const FormatException('Missing evidence ID');
      }
      if (!_valid) return;
      if (!reset && evidence != _evidence) {
        throw const TraceabilityFailure(
          'Requirement changed. Refresh and review.',
          409,
        );
      }
      if (_caseId != null && evidence != _openedEvidence) _currentCase = false;
      final page = TraceabilityPage.fromJson(
        await _repo.request(
          _path,
          widget.projectId,
          _token,
          permitted: _read,
          query: {'offset': _next, 'limit': 30},
        ),
      );
      if (!_valid) return;
      setState(() {
        _evidence = evidence;
        _rows.addAll(page.items);
        _next = page.nextOffset;
      });
    } catch (e) {
      _fail(e);
    } finally {
      if (_valid) setState(() => _busy = false);
    }
  }

  String? _openedEvidence;
  void _switch({bool defects = false, Map<String, dynamic>? test}) {
    if (_busy) return;
    final id = test?['id'];
    if (test != null && (id is! String || id.isEmpty)) return;
    setState(() {
      _defects = defects;
      _caseId = id as String?;
      _openedEvidence = _evidence;
      _currentCase =
          test != null &&
          test['evidenceId'] == _evidence &&
          test['state'] != 'needsReview';
    });
    _load(reset: true);
  }

  Future<Map<String, dynamic>?> _form(
    String title,
    Map<String, int> fields, {
    bool execution = false,
  }) async {
    final values = <String, String>{};
    var outcome = 'passed';
    return showDialog<Map<String, dynamic>>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, update) => PermissionDetailBoundary(
          access: _access,
          child: AlertDialog(
            title: Text(title),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (execution)
                    DropdownButton<String>(
                      value: outcome,
                      items: ['passed', 'failed', 'blocked']
                          .map(
                            (v) => DropdownMenuItem(value: v, child: Text(v)),
                          )
                          .toList(),
                      onChanged: (v) {
                        if (v != null) update(() => outcome = v);
                      },
                    ),
                  for (final field in fields.entries)
                    TextField(
                      maxLength: field.value,
                      maxLines: field.value > 200 ? 3 : 1,
                      decoration: InputDecoration(labelText: field.key),
                      onChanged: (v) =>
                          update(() => values[field.key] = v.trim()),
                    ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed:
                    fields.keys.every((key) => (values[key] ?? '').isNotEmpty)
                    ? () => Navigator.pop(context, <String, dynamic>{
                        ...values,
                        if (execution) 'outcome': outcome,
                      })
                    : null,
                child: const Text('Confirm'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _save(Map<String, dynamic> body, {String? remove}) async {
    final evidence = _evidence;
    if (!_valid || _busy || !_edit || evidence == null) return;
    setState(() => _busy = true);
    var success = false;
    try {
      await _repo.request(
        '$_path${remove == null ? '' : '/${Uri.encodeComponent(remove)}'}',
        widget.projectId,
        _token,
        permitted: _write,
        body: remove == null ? {...body, 'expectedEvidenceId': evidence} : null,
        delete: remove != null,
        query: {if (remove != null) 'expectedEvidenceId': evidence},
      );
      success = true;
    } catch (e) {
      _fail(e);
    } finally {
      if (_valid) setState(() => _busy = false);
    }
    if (success && _valid) await _load(reset: true);
  }

  Future<void> _add() async {
    final evidence = _evidence;
    if (!_valid || evidence == null) return;
    final result = await _form(
      _defects
          ? 'Link Jira defect'
          : _caseId == null
          ? 'Create test case'
          : 'Record execution',
      _defects
          ? {'issueKey': 64}
          : _caseId == null
          ? {'title': 200, 'steps': 4000, 'expectedResult': 2000}
          : {'observedResult': 2000, 'evidenceNote': 4000},
      execution: !_defects && _caseId != null,
    );
    if (result == null || !_valid || evidence != _evidence) return;
    await _save({...result, if (!_defects) 'requestId': const Uuid().v4()});
  }

  Future<void> _linkFailed(Map<String, dynamic> row) async {
    final id = row['id'], evidence = _evidence;
    if (id is! String ||
        evidence == null ||
        !_currentCase ||
        row['outcome'] != 'failed') {
      return;
    }
    final result = await _form('Link defect to failed execution', {
      'issueKey': 64,
    });
    if (!_valid || result == null || evidence != _evidence || _busy) return;
    setState(() => _busy = true);
    try {
      await _repo.request(
        '$_base/defects',
        widget.projectId,
        _token,
        body: {
          ...result,
          'testExecutionId': id,
          'expectedEvidenceId': evidence,
        },
        permitted: TraceabilityRepository.canEditJira,
      );
      if (mounted && _valid) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('Defect linked.')));
      }
    } catch (e) {
      _fail(e);
    } finally {
      if (_valid) setState(() => _busy = false);
    }
  }

  Future<void> _remove(Map<String, dynamic> row) async {
    final id = row['linkId'] ?? row['id'];
    final evidence = _evidence;
    if (id is! String || evidence == null) return;
    final yes = await showDialog<bool>(
      context: context,
      builder: (context) => PermissionDetailBoundary(
        access: _access,
        child: AlertDialog(
          title: const Text('Remove defect link?'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Remove'),
            ),
          ],
        ),
      ),
    );
    if (yes == true && _valid && evidence == _evidence) {
      await _save({}, remove: id);
    }
  }

  @override
  Widget build(BuildContext context) => WorkspaceDetailScaffold(
    appBar: AppBar(title: const Text('Testing & defects')),
    body: PermissionDetailBoundary(
      access: _access,
      child: Column(
        children: [
          Wrap(
            spacing: 8,
            children: [
              TextButton(
                onPressed: _busy ? null : () => _switch(),
                child: const Text('Test cases'),
              ),
              if (TraceabilityRepository.canReadJira(_access.allows))
                TextButton(
                  onPressed: _busy ? null : () => _switch(defects: true),
                  child: const Text('Defects'),
                ),
            ],
          ),
          if (_caseId != null && !_currentCase)
            const Text('Historical test case: recording disabled.'),
          if (_edit && _evidence != null && (_caseId == null || _currentCase))
            FilledButton(
              onPressed: _busy ? null : _add,
              child: Text(
                _defects
                    ? 'Link defect'
                    : _caseId == null
                    ? 'Create test case'
                    : 'Record execution',
              ),
            ),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                if (_error != null) Text(_error!),
                for (final row in _rows)
                  Card(
                    child: ListTile(
                      title: Text(
                        '${row['title'] ?? row['issueKey'] ?? row['outcome'] ?? 'Evidence'}',
                      ),
                      subtitle: Text(
                        [
                          if (!_defects && _caseId == null)
                            'Version ${row['sourceVersion']} — ${row['evidenceId'] == _evidence ? 'Current' : 'Needs review'}',
                          row['steps'],
                          row['expectedResult'],
                          if (!_defects && _caseId == null)
                            'Latest execution: ${(row['latestExecution'] as Map?)?['outcome'] ?? 'Not executed'}',
                          row['observedResult'],
                          row['evidenceNote'],
                          row['recordedAtUtc'],
                          row['summary'],
                          row['status'],
                          row['defectState'],
                          row['retestState'],
                          row['linkState'],
                        ].where((v) => v != null).join('\n'),
                      ),
                      onTap: !_busy && !_defects && _caseId == null
                          ? () => _switch(test: row)
                          : null,
                      trailing: _defects && _edit
                          ? IconButton(
                              onPressed: _busy ? null : () => _remove(row),
                              icon: const Icon(Icons.link_off),
                              tooltip: 'Remove defect link',
                            )
                          : _caseId != null &&
                                _currentCase &&
                                row['outcome'] == 'failed' &&
                                TraceabilityRepository.canEditJira(
                                  _access.allows,
                                )
                          ? IconButton(
                              onPressed: _busy ? null : () => _linkFailed(row),
                              icon: const Icon(Icons.link),
                              tooltip: 'Link failed execution to Jira bug',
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
                else if (_rows.isEmpty)
                  const Text('No visible records.'),
              ],
            ),
          ),
        ],
      ),
    ),
  );
}
