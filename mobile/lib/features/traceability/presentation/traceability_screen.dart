import 'delivery_review_screen.dart';
import 'testing_evidence_screen.dart';
import 'evidence_links_screen.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:syntrace/core/permissions/permission_detail_boundary.dart';
import 'package:syntrace/core/permissions/permission_runtime.dart';
import '../data/traceability_repository.dart';

class TraceabilityScreen extends StatelessWidget {
  final String projectId;
  const TraceabilityScreen({super.key, required this.projectId});
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Requirements traceability')),
    body: PermissionDetailBoundary(
      access: PermissionRuntime.instance.cubit.state,
      child: _Catalog(projectId: projectId),
    ),
  );
}

class _Catalog extends StatefulWidget {
  final String projectId;
  const _Catalog({required this.projectId});
  @override
  State<_Catalog> createState() => _CatalogState();
}

class _CatalogState extends State<_Catalog> {
  final _search = TextEditingController();
  String _term = '';
  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Column(
    children: [
      Padding(
        padding: const EdgeInsets.all(12),
        child: TextField(
          controller: _search,
          maxLength: 200,
          textInputAction: TextInputAction.search,
          decoration: InputDecoration(
            labelText: 'Search requirements',
            suffixIcon: IconButton(
              icon: const Icon(Icons.search),
              onPressed: () => setState(() => _term = _search.text.trim()),
            ),
          ),
          onSubmitted: (value) => setState(() => _term = value.trim()),
        ),
      ),
      Expanded(
        child: _PagedRecords(
          key: ValueKey(_term),
          projectId: widget.projectId,
          path: TraceabilityRepository.base,
          query: {if (_term.isNotEmpty) 'search': _term},
          onTap: (row) => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => _RequirementDetail(
                projectId: widget.projectId,
                id: row['requirementId'] as String,
              ),
            ),
          ),
        ),
      ),
    ],
  );
}

class _PagedRecords extends StatefulWidget {
  final String projectId, path;
  final Map<String, dynamic> query;
  final void Function(Map<String, dynamic>)? onTap;
  final bool Function(bool Function(String)) permitted;
  const _PagedRecords({
    super.key,
    required this.projectId,
    required this.path,
    this.query = const {},
    this.onTap,
    this.permitted = TraceabilityRepository.canRead,
  });
  @override
  State<_PagedRecords> createState() => _PagedRecordsState();
}

class _PagedRecordsState extends State<_PagedRecords> {
  final _token = CancelToken();
  final _repo = TraceabilityRepository();
  final _items = <Map<String, dynamic>>[];
  int? _next = 0;
  bool _busy = false;
  String? _error;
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

  Future<void> _load() async {
    if (_busy || _next == null) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final page = TraceabilityPage.fromJson(
        await _repo.request(
          widget.path,
          widget.projectId,
          _token,
          permitted: widget.permitted,
          query: {...widget.query, 'offset': _next, 'limit': 30},
        ),
      );
      if (!mounted) return;
      setState(() {
        _items.addAll(page.items);
        _next = page.nextOffset;
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _items.clear();
          _next = 0;
          _error = e is TraceabilityFailure
              ? e.message
              : 'Unable to load records.';
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => ListView(
    padding: const EdgeInsets.all(12),
    children: [
      for (final row in _items)
        Card(
          child: ListTile(
            title: Text(
              (row['requirement'] ??
                      row['issueKey'] ??
                      row['label'] ??
                      row['entityId'] ??
                      'Evidence')
                  .toString(),
            ),
            subtitle: Text(
              [
                if (row['sourceTitle'] != null) row['sourceTitle'],
                if (row['sourceVersion'] != null)
                  'Version ${row['sourceVersion']}',
                if (row['status'] != null) row['status'],
                if (row['evidenceId'] != null) 'Evidence: ${row['evidenceId']}',
              ].join('\n'),
            ),
            onTap: widget.onTap == null ? null : () => widget.onTap!(row),
          ),
        ),
      if (_error != null) Text(_error!),
      if (_busy)
        const Center(child: CircularProgressIndicator())
      else if (_next != null)
        TextButton(
          onPressed: _load,
          child: Text(_error != null ? 'Retry' : 'Load more'),
        )
      else if (_items.isEmpty)
        const Center(child: Text('No visible records.')),
    ],
  );
}

class _RequirementDetail extends StatefulWidget {
  final String projectId, id;
  const _RequirementDetail({required this.projectId, required this.id});
  @override
  State<_RequirementDetail> createState() => _RequirementDetailState();
}

class _RequirementDetailState extends State<_RequirementDetail> {
  final _token = CancelToken();
  final _repo = TraceabilityRepository();
  late final _access = PermissionRuntime.instance.cubit.state;
  late Future<Map<String, dynamic>> _detail;
  String get _path => TraceabilityRepository.requirementPath(widget.id);
  @override
  void initState() {
    super.initState();
    _detail = _repo.request(_path, widget.projectId, _token);
  }

  @override
  void dispose() {
    _token.cancel();
    super.dispose();
  }

  void _open(
    String title,
    String suffix,
    bool Function(bool Function(String)) permitted,
  ) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => Scaffold(
          appBar: AppBar(title: Text(title)),
          body: PermissionDetailBoundary(
            access: _access,
            child: _PagedRecords(
              projectId: widget.projectId,
              path: '$_path/$suffix',
              permitted: permitted,
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Requirement')),
    body: PermissionDetailBoundary(
      access: _access,
      child: FutureBuilder<Map<String, dynamic>>(
        future: _detail,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snapshot.hasError) {
            return Center(
              child: Text(
                snapshot.error is TraceabilityFailure
                    ? snapshot.error.toString()
                    : 'Unable to load requirement.',
              ),
            );
          }
          final row = snapshot.data!;
          return ListView(
            padding: const EdgeInsets.all(20),
            children: [
              Text(
                row['requirement'].toString(),
                style: Theme.of(context).textTheme.headlineSmall,
              ),
              const SizedBox(height: 16),
              Text('Source: ${row['sourceTitle']}'),
              Text('Published version: ${row['sourceVersion']}'),
              Text('Evidence: ${row['evidenceId']}'),
              const SizedBox(height: 16),
              if (row['quote'] != null) SelectableText(row['quote'].toString()),
              if (TraceabilityRepository.canReadJira(_access.allows) ||
                  TraceabilityRepository.canReadGitHub(_access.allows))
                ListTile(
                  title: const Text('Manage evidence links'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => EvidenceLinksScreen(
                        projectId: widget.projectId,
                        requirementId: widget.id,
                      ),
                    ),
                  ),
                ),
              ListTile(
                title: const Text('Testing & defects'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => TestingEvidenceScreen(
                      projectId: widget.projectId,
                      requirementId: widget.id,
                    ),
                  ),
                ),
              ),
              ListTile(
                title: const Text('Coverage, impact & delivery'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => DeliveryReviewScreen(
                      projectId: widget.projectId,
                      requirementId: widget.id,
                    ),
                  ),
                ),
              ),
              ListTile(
                title: const Text('Version history'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => _open(
                  'Version history',
                  'history',
                  TraceabilityRepository.canRead,
                ),
              ),
              if (TraceabilityRepository.canReadJira(_access.allows))
                ListTile(
                  title: const Text('Jira links'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => _open(
                    'Jira links',
                    'jira-links',
                    TraceabilityRepository.canReadJira,
                  ),
                ),
              if (TraceabilityRepository.canReadGitHub(_access.allows))
                ListTile(
                  title: const Text('GitHub links'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => _open(
                    'GitHub links',
                    'github-links',
                    TraceabilityRepository.canReadGitHub,
                  ),
                ),
            ],
          );
        },
      ),
    ),
  );
}
