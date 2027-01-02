import 'package:syntrace/shared/widgets/design_system/workspace_motion.dart';
import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';
import '../data/requirement_matrix_model.dart';
import '../data/traceability_repository.dart';
import 'widgets/requirement_matrix_record_card.dart';
import 'package:syntrace/shared/widgets/workspace_status_view.dart';

class RequirementMatrixView extends StatefulWidget {
  final String projectId;
  final Future<void> Function(RequirementMatrixRow) onOpen;
  final Future<void> Function(RequirementMatrixRow)? onGraph;
  const RequirementMatrixView({
    super.key,
    required this.projectId,
    required this.onOpen,
    this.onGraph,
  });
  @override
  State<RequirementMatrixView> createState() => _RequirementMatrixViewState();
}

class _RequirementMatrixViewState extends State<RequirementMatrixView> {
  final _repo = TraceabilityRepository();
  final _search = TextEditingController();
  final _horizontal = ScrollController();
  CancelToken? _token;
  RequirementMatrixPage? _page;
  String? _error, _source;
  String _term = '';
  bool _loading = true;
  int _requestedOffset = 0;
  @override
  void initState() {
    super.initState();
    _load(0);
  }

  @override
  void dispose() {
    _token?.cancel();
    _search.dispose();
    _horizontal.dispose();
    super.dispose();
  }

  Future<void> _load(int offset) async {
    _token?.cancel();
    final token = CancelToken();
    _token = token;
    setState(() {
      _page = null;
      _error = null;
      _loading = true;
      _requestedOffset = offset;
    });
    try {
      final page = RequirementMatrixPage.fromJson(
        await _repo.request(
          '${TraceabilityRepository.base}/matrix',
          widget.projectId,
          token,
          query: {
            'offset': offset,
            'limit': 30,
            if (_term.isNotEmpty) 'search': _term,
            if (_source != null) 'sourceKind': _source,
          },
        ),
      );
      if (!mounted || !identical(_token, token) || token.isCancelled) return;
      if (page.projectId != widget.projectId || page.offset != offset) {
        throw const FormatException('Unexpected matrix scope');
      }
      setState(() {
        _page = page;
        _loading = false;
      });
    } catch (e) {
      if (!mounted || !identical(_token, token) || token.isCancelled) return;
      setState(() {
        _error = e is TraceabilityFailure
            ? e.message
            : 'Unable to load traceability matrix.';
        _loading = false;
      });
    }
  }

  Future<void> _open(RequirementMatrixRow row) async {
    await widget.onOpen(row);
    if (mounted) await _load(_requestedOffset);
  }

  String _count(int? n) => n?.toString() ?? 'Not available';
  String _percent(num? n) => n == null ? 'Not available' : '$n%';
  String _state(String state) => switch (state) {
    'available' => 'Available',
    'partial' => 'Partial data',
    'restricted' => 'Restricted access',
    'unavailable' => 'Unavailable',
    'noCases' => 'No test cases',
    'needsReview' => 'Needs review',
    'reportedFailed' => 'Reported failures',
    'blocked' => 'Blocked',
    'unknown' => 'Unknown outcome',
    'incomplete' => 'Incomplete',
    'allReportedPassed' => 'All reported passed',
    'notEvaluated' => 'Current delivery not evaluated',
    _ => state,
  };
  Widget _cell(List<String> lines, {double width = 190}) => SizedBox(
    width: width,
    child: Padding(
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < lines.length; i++)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Text(
                lines[i],
                style: i == 0
                    ? const TextStyle(fontWeight: FontWeight.w600)
                    : null,
              ),
            ),
        ],
      ),
    ),
  );
  DataRow _row(RequirementMatrixRow r) {
    final j = r.jira, g = r.github, t = r.testing, d = r.latestRecordedDecision;
    return DataRow(
      cells: [
        DataCell(
          Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _cell([
                r.requirement,
                r.sourceTitle,
                'Version ${r.sourceVersion}',
              ], width: 280),
              if (widget.onGraph != null)
                TextButton.icon(
                  onPressed: () => widget.onGraph!(r),
                  icon: const Icon(Icons.account_tree_outlined),
                  label: const Text('View traceability graph'),
                ),
            ],
          ),
          onTap: () => _open(r),
        ),
        DataCell(
          _cell([
            _state(j.state),
            'Linked work: ${_count(j.linkedWorkItems)}',
            'Done: ${_count(j.doneWorkItems)}',
            'Open: ${_count(j.openWorkItems)}',
            'Unknown status: ${_count(j.unknownWorkItemStatus)}',
            'Unclassified: ${_count(j.unclassifiedIssues)}',
            'Evidence needs review: ${_count(j.needsReviewLinks)}',
          ]),
          onTap: () => _open(r),
        ),
        DataCell(
          _cell([
            _state(g.state),
            'Confirmed commits: ${g.canReadActivity ? _count(g.confirmedCommits) : 'Restricted'}',
            'Confirmed PRs: ${g.canReadActivity ? _count(g.confirmedPullRequests) : 'Restricted'}',
            'Confirmed files: ${g.canReadCode ? _count(g.confirmedFiles) : 'Restricted'}',
            'Evidence needs review: ${_count(g.needsReviewLinks)}',
          ]),
          onTap: () => _open(r),
        ),
        DataCell(
          _cell([
            _state(t.state),
            'Manual reported evidence',
            'Current cases: ${t.currentCases}',
            'Executed: ${t.executedCases} (${_percent(t.executionCoveragePercent)})',
            'Reported passed: ${t.reportedPassed} (${_percent(t.reportedPassCoveragePercent)})',
            'Failed: ${t.reportedFailed} · Blocked: ${t.blocked}',
            'Not executed: ${t.notExecuted} · Unknown: ${t.unknownOutcome}',
            'Prior revision cases: ${t.priorRevisionCases}',
          ], width: 240),
          onTap: () => _open(r),
        ),
        DataCell(
          _cell([
            _state(j.state),
            'Linked defects: ${_count(j.linkedDefects)}',
            'Open: ${_count(j.openDefects)}',
            'Closed in Jira: ${_count(j.closedInJiraDefects)}',
            'Unknown status: ${_count(j.unknownDefectStatus)}',
            'Closed ≠ verified fixed',
          ]),
          onTap: () => _open(r),
        ),
        DataCell(
          _cell([
            _state(r.deliveryEvaluationState),
            if (r.deliveryEvaluationState != 'restricted') ...[
              if (d == null)
                'No recorded decision'
              else ...[
                'Previously recorded: ${d.decision}',
                'Version ${d.sourceVersion}',
                d.matchesCurrentRequirementRevision
                    ? 'Same requirement revision'
                    : 'Earlier requirement revision',
                'Not confirmation of current delivery',
              ],
              'Open requirement for current evaluation',
            ],
          ], width: 240),
          onTap: () => _open(r),
        ),
      ],
    );
  }

  Widget _compactRecords(RequirementMatrixPage page) => SliverList.builder(
    key: ValueKey((page.offset, _term, _source)),
    itemCount: page.items.length,
    itemBuilder: (context, index) {
      final r = page.items[index];
      final cells = _row(r).cells;
      const titles = [
        'Jira tasks',
        'GitHub evidence',
        'Testing coverage',
        'Defects',
        'Recorded delivery decision',
      ];
      return WorkspaceArrival(
        index: index,
        child: Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: RequirementMatrixRecordCard(
            key: ValueKey(r.requirementId),
            requirement: r.requirement,
            source: '${r.sourceTitle} · Version ${r.sourceVersion}',
            sections: [
              for (var i = 0; i < titles.length; i++)
                (title: titles[i], content: cells[i + 1].child),
            ],
            onOpen: () => _open(r),
            onGraph: widget.onGraph == null ? null : () => widget.onGraph!(r),
          ),
        ),
      );
    },
  );

  Widget _filters(BuildContext context) {
    final search = TextField(
      controller: _search,
      maxLength: 200,
      textInputAction: TextInputAction.search,
      decoration: InputDecoration(
        labelText: 'Search requirements',
        counterText: '',
        suffixIcon: IconButton(
          tooltip: 'Search',
          icon: const Icon(Icons.search),
          onPressed: () {
            _term = _search.text.trim();
            _load(0);
          },
        ),
      ),
      onSubmitted: (v) {
        _term = v.trim();
        _load(0);
      },
    );
    final sources = Row(
      children: [
        Expanded(
          child: DropdownButtonFormField<String>(
            initialValue: _source ?? '',
            decoration: const InputDecoration(labelText: 'Source'),
            isExpanded: true,
            items: const [
              DropdownMenuItem(value: '', child: Text('All sources')),
              DropdownMenuItem(
                value: 'Requirements',
                child: Text('Requirements'),
              ),
              DropdownMenuItem(
                value: 'MeetingNotes',
                child: Text('Meeting notes'),
              ),
            ],
            onChanged: (v) {
              _source = v == '' ? null : v;
              _load(0);
            },
          ),
        ),
        IconButton(
          tooltip: 'Refresh matrix',
          onPressed: _loading ? null : () => _load(_requestedOffset),
          icon: const Icon(Icons.refresh),
        ),
      ],
    );
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.all(14),
      margin: const EdgeInsets.fromLTRB(12, 8, 12, 12),
      decoration: BoxDecoration(
        color: theme.colorScheme.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: theme.colorScheme.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          LayoutBuilder(
            builder: (context, box) {
              final wide = box.maxWidth >= 630 &&
                  MediaQuery.textScalerOf(context).scale(14) <= 18;
              return Wrap(
                spacing: 12,
                runSpacing: 10,
                children: [
                  SizedBox(
                    width: wide ? box.maxWidth - 288 : box.maxWidth,
                    child: search,
                  ),
                  SizedBox(
                    width: wide ? 276 : box.maxWidth,
                    child: sources,
                  ),
                ],
              );
            },
          ),
          const SizedBox(height: 10),
          Text(
            'Counts cover visible evidence. Recorded decisions describe '
            'delivery at the time of review.',
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }

  Widget _table(RequirementMatrixPage page) {
    return Scrollbar(
      controller: _horizontal,
      thumbVisibility: true,
      child: SingleChildScrollView(
        controller: _horizontal,
        scrollDirection: Axis.horizontal,
        child: SingleChildScrollView(
          child: DataTable(
            headingRowColor: WidgetStatePropertyAll(
              Theme.of(context).colorScheme.surfaceContainerLow,
            ),
            columnSpacing: 20,
            dataRowMinHeight: 100,
            dataRowMaxHeight: double.infinity,
            columns: const [
              DataColumn(label: Text('Requirement')),
              DataColumn(label: Text('Jira tasks')),
              DataColumn(label: Text('GitHub evidence')),
              DataColumn(label: Text('Testing coverage')),
              DataColumn(label: Text('Defects')),
              DataColumn(
                label: Text('Recorded delivery decision'),
              ),
            ],
            rows: page.items.map(_row).toList(),
          ),
        ),
      ),
    );
  }

  Widget _footer(RequirementMatrixPage page) =>
      Padding(
        padding: const EdgeInsets.all(8),
        child: Column(
          children: [
            Text(
              'Calculated at ${page.calculatedAtUtc.toUtc().toIso8601String()} (UTC)',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                IconButton(
                  tooltip: 'Previous page',
                  onPressed: page.offset == 0
                      ? null
                      : () => _load(
                          (page.offset - page.limit)
                              .clamp(0, page.offset)
                              .toInt(),
                        ),
                  icon: const Icon(Icons.chevron_left),
                ),
                Flexible(
                  child: Text(
                    page.items.isEmpty
                        ? '${page.total} visible requirements'
                        : '${page.offset + 1}–${page.offset + page.items.length} of ${page.total}',
                  ),
                ),
                IconButton(
                  tooltip: 'Next page',
                  onPressed: page.nextOffset == null
                      ? null
                      : () => _load(page.nextOffset!),
                  icon: const Icon(Icons.chevron_right),
                ),
              ],
            ),
          ],
        ),
      );

  @override
  Widget build(BuildContext context) {
    final page = _page;
    return LayoutBuilder(
      builder: (context, bounds) {
        final compact = bounds.maxWidth < 900 || bounds.maxHeight < 540 ||
            MediaQuery.textScalerOf(context).scale(1) > 1.25;
        if (!compact && page != null && page.items.isNotEmpty &&
            !_loading && _error == null) {
          return Column(
            children: [
              _filters(context),
              Expanded(child: _table(page)),
              _footer(page),
            ],
          );
        }
        return CustomScrollView(
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          slivers: [
            SliverToBoxAdapter(child: _filters(context)),
            if (_loading || _error != null || page == null || page.items.isEmpty)
              SliverToBoxAdapter(
                child: _loading
                    ? const Center(child: CircularProgressIndicator())
                    : _error != null
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.all(16),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(_error!),
                              TextButton(
                                onPressed: () => _load(_requestedOffset),
                                child: const Text('Retry'),
                              ),
                            ],
                          ),
                        ),
                      )
                    : WorkspaceStatusView(
                        title: 'No visible requirements',
                        message: _term.isNotEmpty || _source != null
                            ? 'No requirements match this search and source. Try different filters.'
                            : 'No requirements were returned for this project under your current access.',
                        icon: Icons.fact_check_outlined,
                        actionLabel: 'Refresh requirements',
                        onRetry: () => _load(_requestedOffset),
                      ),
              )
            else
              SliverPadding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                sliver: _compactRecords(page),
              ),
            if (page != null)
              SliverToBoxAdapter(child: _footer(page)),
          ],
        );
      },
    );
  }
}
