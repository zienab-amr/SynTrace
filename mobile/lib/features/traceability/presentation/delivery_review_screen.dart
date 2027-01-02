import 'package:syntrace/shared/widgets/layouts/app_page_scaffold.dart';
import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';
import 'package:syntrace/core/permissions/permission_detail_boundary.dart';
import 'package:syntrace/core/permissions/permission_runtime.dart';
import '../data/traceability_repository.dart';

class DeliveryReviewScreen extends StatefulWidget {
  final String projectId, requirementId;
  const DeliveryReviewScreen({
    super.key,
    required this.projectId,
    required this.requirementId,
  });
  @override
  State<DeliveryReviewScreen> createState() => _DeliveryReviewScreenState();
}

class _DeliveryReviewScreenState extends State<DeliveryReviewScreen> {
  final _repo = TraceabilityRepository();
  final _token = CancelToken();
  late final _access = PermissionRuntime.instance.cubit.state;
  String _section = 'coverage';
  Map<String, dynamic>? _data;
  String? _error;
  bool _busy = false;
  int _limit = 30;
  String get _base =>
      TraceabilityRepository.requirementPath(widget.requirementId);
  bool get _valid =>
      mounted &&
      !_token.isCancelled &&
      identical(_access, PermissionRuntime.instance.cubit.state);
  static bool _write(bool Function(String) allows) =>
      TraceabilityRepository.canEditJira(allows) &&
      allows('GitHub.ReadActivity') &&
      allows('GitHub.ReadCode');
  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _token.cancel();
    super.dispose();
  }

  void _failure(Object e) {
    if (!_valid) return;
    setState(() {
      _data = null;
      _error = e is TraceabilityFailure
          ? (e.status == 409
                ? 'Evidence changed. Refresh and review before making another decision.'
                : e.message)
          : 'Unable to load or record evidence. Refresh to check the current server state.';
    });
  }

  Future<void> _load() async {
    if (!_valid || _busy) return;
    setState(() {
      _busy = true;
      _error = null;
      _data = null;
    });
    try {
      final row = await _repo.request(
        '$_base/$_section',
        widget.projectId,
        _token,
        query: {if (_section == 'impact') 'limit': _limit},
      );
      if (row['requirementId'] != widget.requirementId ||
          row['evidenceId'] is! String ||
          (row['evidenceId'] as String).isEmpty) {
        throw const FormatException('Invalid evidence identity');
      }
      if (_valid) setState(() => _data = row);
    } catch (e) {
      _failure(e);
    } finally {
      if (_valid) setState(() => _busy = false);
    }
  }

  bool _canDecide(Map<String, dynamic> row, String decision) {
    if (!_write(_access.allows) || row['state'] == 'restricted') return false;
    if (decision == 'withdrawn') {
      return row['latestDecision'] is Map &&
          (row['latestDecision'] as Map)['decision'] == 'accepted' &&
          (row['latestDecision'] as Map)['id'] is String;
    }
    return [
          'readyForReview',
          'needsReview',
          'withdrawn',
        ].contains(row['state']) &&
        row['blockers'] is List &&
        (row['blockers'] as List).isEmpty &&
        row['evidenceFingerprint'] is String &&
        (row['evidenceFingerprint'] as String).isNotEmpty;
  }

  Future<void> _decide(String decision) async {
    final row = _data;
    if (!_valid || _busy || row == null || !_canDecide(row, decision)) return;
    var note = '';
    final result = await showDialog<String>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, update) => PermissionDetailBoundary(
          access: _access,
          child: AlertDialog(
            title: Text(
              decision == 'accepted'
                  ? 'Accept reviewed evidence?'
                  : 'Withdraw acceptance?',
            ),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    'Requirement version ${row['sourceVersion']}. This is a reviewer attestation, not proof of deployment.',
                  ),
                  TextField(
                    maxLength: 2000,
                    maxLines: 4,
                    decoration: const InputDecoration(labelText: 'Review note'),
                    onChanged: (v) => update(() => note = v.trim()),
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
                onPressed: note.isEmpty
                    ? null
                    : () => Navigator.pop(context, note),
                child: const Text('Confirm'),
              ),
            ],
          ),
        ),
      ),
    );
    if (!_valid ||
        result == null ||
        _busy ||
        !identical(row, _data) ||
        !_canDecide(row, decision)) {
      return;
    }
    final latest = row['latestDecision'];
    if (latest != null && (latest is! Map || latest['id'] is! String)) return;
    setState(() {
      _busy = true;
      _data = null;
      _error = null;
    });
    try {
      await _repo.request(
        '$_base/delivery/decisions',
        widget.projectId,
        _token,
        permitted: _write,
        body: {
          'requestId': const Uuid().v4(),
          'expectedEvidenceId': row['evidenceId'],
          'expectedDecisionId': latest is Map ? latest['id'] : null,
          'decision': decision,
          'expectedFingerprint': decision == 'accepted'
              ? row['evidenceFingerprint']
              : null,
          'note': result,
        },
      );
    } catch (e) {
      _failure(e);
    } finally {
      if (_valid) setState(() => _busy = false);
    }
    if (_valid && _error == null) await _load();
  }

  String _label(String key) {
    final s = key.replaceAllMapped(
      RegExp(r'([a-z0-9])([A-Z])'),
      (m) => '${m[1]} ${m[2]}',
    );
    return s.isEmpty ? s : '${s[0].toUpperCase()}${s.substring(1)}';
  }

  Widget _field(String key, dynamic value) {
    if (value is Map) {
      return Card(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(_label(key), style: Theme.of(context).textTheme.titleMedium),
              for (final entry in value.entries)
                _field(entry.key.toString(), entry.value),
            ],
          ),
        ),
      );
    }
    if (value is List) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(_label(key), style: Theme.of(context).textTheme.titleSmall),
            if (value.isEmpty) const Text('No visible entries'),
            for (final item in value)
              if (item is Map)
                _field('Evidence item', item)
              else
                Text(_label(item.toString())),
          ],
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Text(
        '${_label(key)}: ${value == null
            ? 'Not available / not applicable'
            : key == 'state'
            ? _label(value.toString())
            : value}',
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final row = _data;
    return WorkspaceDetailScaffold(
      appBar: AppBar(
        title: const Text('Evidence review'),
        actions: [
          IconButton(
            onPressed: _busy ? null : _load,
            icon: const Icon(Icons.refresh),
            tooltip: 'Refresh',
          ),
        ],
      ),
      body: PermissionDetailBoundary(
        access: _access,
        child: Column(
          children: [
            Wrap(
              spacing: 8,
              children: [
                for (final section in ['coverage', 'impact', 'delivery'])
                  ChoiceChip(
                    label: Text(_label(section)),
                    selected: _section == section,
                    onSelected: _busy
                        ? null
                        : (_) {
                            if (section != _section) {
                              setState(() {
                                _section = section;
                                _limit = 30;
                              });
                              _load();
                            }
                          },
                  ),
              ],
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  if (_section == 'coverage')
                    const Text(
                      'Visible evidence and recorded test coverage, not implementation completeness.',
                    ),
                  if (_section == 'impact')
                    const Text(
                      'Visible review candidates only. An empty result does not prove there is no impact.',
                    ),
                  if (_section == 'delivery')
                    const Text(
                      'Reviewer acceptance is not proof of production deployment.',
                    ),
                  if (_busy) const Center(child: CircularProgressIndicator()),
                  if (_error != null) ...[
                    Text(_error!),
                    TextButton(
                      onPressed: _load,
                      child: const Text('Refresh and review'),
                    ),
                  ],
                  if (row != null) ...[
                    for (final entry in row.entries)
                      if (![
                        'requirementId',
                        'evidenceFingerprint',
                      ].contains(entry.key))
                        _field(entry.key, entry.value),
                    if (_section == 'impact' &&
                        _limit < 100 &&
                        row.values.any((v) => v is Map && v['limited'] == true))
                      TextButton(
                        onPressed: () {
                          setState(() => _limit = 100);
                          _load();
                        },
                        child: const Text(
                          'Show up to 100 candidates per section',
                        ),
                      ),
                    if (_section == 'delivery' && _canDecide(row, 'accepted'))
                      FilledButton(
                        onPressed: () => _decide('accepted'),
                        child: const Text('Accept reviewed evidence'),
                      ),
                    if (_section == 'delivery' && _canDecide(row, 'withdrawn'))
                      OutlinedButton(
                        onPressed: () => _decide('withdrawn'),
                        child: const Text('Withdraw acceptance'),
                      ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
