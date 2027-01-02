import 'package:syntrace/shared/widgets/web_icon.dart';
import 'package:syntrace/shared/presentation/internal_reference_display.dart';
import 'dart:math' as math;
import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter/services.dart';
import 'package:flutter/foundation.dart' show listEquals, mapEquals;
import 'package:syntrace/core/cache/cache_authorization_fence.dart';
import 'package:syntrace/core/cache/cache_scope.dart';
import 'package:syntrace/core/cache/cache_session_guard.dart';
import 'package:syntrace/core/permissions/permission_cubit.dart';
import 'package:syntrace/core/permissions/permission_snapshot.dart';
import 'package:syntrace/core/permissions/permission_detail_boundary.dart';
import 'package:syntrace/core/permissions/permission_runtime.dart';
import 'package:syntrace/core/services/current_user_service.dart';
import 'package:syntrace/core/theme/app_theme_extension.dart';
import 'package:syntrace/shared/widgets/layouts/app_page_scaffold.dart';
import 'package:syntrace/shared/widgets/design_system/workspace_directory.dart';
import 'package:syntrace/shared/widgets/workspace_status_view.dart';
import '../../data/workspace_graph_data.dart';
import '../../data/workspace_graph_repository.dart';

/// A transient search, tied to the grants that opened the project.
class ProjectGraphSearch {
  ProjectGraphSearch(String name, this.access)
      : query = name.trim().characters.take(200).toString();
  final String query;
  final PermissionSnapshot access;
}

class WorkspaceGraphScreen extends StatelessWidget {
  const WorkspaceGraphScreen({super.key, this.project});
  final ProjectGraphSearch? project;
  @override
  Widget build(BuildContext context) {
    final access = context.watch<PermissionCubit>().state.snapshot;
    return ValueListenableBuilder(
      valueListenable: CurrentUserService.instance.userNotifier,
      builder: (context, user, _) {
        final scope = CacheScope.fromCurrentUser();
        if (access == null ||
            scope == null ||
            !access.allows('Projects.Read') ||
            !access.allows('KnowledgeGraph.Read') ||
            !access.belongsTo(
              companyId: scope.tenantId,
              employeeId: scope.userId,
            )) {
          return const AppPageScaffold(
            title: 'Knowledge Graph',
            child: Center(child: Text('Workspace access is not verified.')),
          );
        }
        final initial = identical(project?.access, access) ? project!.query : '';
        return _GraphBody(
          initial: initial,
          key: ValueKey((
            scope,
            access.revision,
            initial,
            CacheAuthorizationFence.instance.epoch,
          )),
          access: access,
          scope: scope,
        );
      },
    );
  }
}

class _GraphBody extends StatefulWidget {
  const _GraphBody({
    super.key, required this.access, required this.scope, required this.initial,
  });
  final String initial;
  final PermissionSnapshot access;
  final CacheScope scope;
  @override
  State<_GraphBody> createState() => _GraphBodyState();
}

class _GraphBodyState extends State<_GraphBody> {
  final _transform = TransformationController();
  final _search = TextEditingController();
  CancelToken? _token;
  CacheSessionGuard? _guard;
  WorkspaceGraphData? _data;
  bool _loading = true, _error = false;
  WorkspaceRecordKind? _kind;
  String? _selected;
  String _query = '';
  String? _root;
  Size? _viewport;
  bool _needsFit = true;
  bool _browseRecords = false;
  @override
  void initState() {
    super.initState();
    _query = widget.initial;
    _search.text = _query;
    _load();
  }

  Future<void> _load({String? root}) async {
    _token?.cancel();
    final token = CancelToken();
    _token = token;
    setState(() {
      _root = root;
      _loading = true;
      _error = false;
      _data = null;
      _selected = null;
    });
    try {
      final guard = CacheSessionGuard.capture(widget.scope);
      _guard = guard;
      final data = await WorkspaceGraphRepository().load(
        widget.access,
        guard,
        token,
        search: _query,
        nodeId: root,
      );
      if (!mounted || token.isCancelled || !guard.isValid) return;
      setState(() {
        _data = data;
        _selected = root ?? data.records.firstOrNull?.id;
        _browseRecords = false;
        _loading = false;
        _needsFit = true;
      });
    } catch (_) {
      if (!mounted || token.isCancelled) return;
      setState(() {
        _loading = false;
        _error = true;
      });
    }
  }

  @override
  void dispose() {
    _token?.cancel();
    _transform.dispose();
    _search.dispose();
    super.dispose();
  }

  Map<String, Offset> _positions = {};
  List<String>? _layoutIds;
  List<(String, String)>? _layoutEdges;
  Size _scene = Size.zero;
  Set<String> _neighbors = {};
  Offset _point(WorkspaceGraphRecord r) => _positions[r.id]!;
  void _fit(Size size) {
    if (_scene.isEmpty || size.isEmpty) return;
    final scale = math
        .min(size.width / _scene.width, size.height / _scene.height)
        .clamp(.08, 1.0)
        .toDouble();
    _transform.value = Matrix4.identity()
      ..setEntry(0, 0, scale)
      ..setEntry(1, 1, scale)
      ..setEntry(2, 2, scale)
      ..setEntry(0, 3, (size.width - _scene.width * scale) / 2)
      ..setEntry(1, 3, (size.height - _scene.height * scale) / 2);
  }

  void _pan(double x, double y) {
    final m = _transform.value.clone();
    _transform.value = m
      ..setEntry(0, 3, m.entry(0, 3) + x)
      ..setEntry(1, 3, m.entry(1, 3) + y);
  }

  void _zoom(double factor) {
    final size = _viewport;
    if (size == null) return;
    final center = size.center(Offset.zero);
    final scene = _transform.toScene(center);
    final scale = (_transform.value.getMaxScaleOnAxis() * factor)
        .clamp(.08, 2.5)
        .toDouble();
    _transform.value = Matrix4.identity()
      ..setEntry(0, 0, scale)
      ..setEntry(1, 1, scale)
      ..setEntry(2, 2, scale)
      ..setEntry(0, 3, center.dx - scene.dx * scale)
      ..setEntry(1, 3, center.dy - scene.dy * scale);
  }

  void _explore(WorkspaceGraphRecord record) {
    _search.clear();
    _query = '';
    _kind = null;
    _load(root: record.id);
  }

  void _select(WorkspaceGraphRecord record, {bool focus = false}) {
    setState(() {
      _selected = record.id;
      _needsFit = true;
    });
    final size = _viewport;
    if (!focus ||
        size == null ||
        _browseRecords ||
        !_positions.containsKey(record.id)) {
      return;
    }
    final scale = math.max(.9, _transform.value.getMaxScaleOnAxis());
    final p = _point(record);
    _transform.value = Matrix4.identity()
      ..setEntry(0, 0, scale)
      ..setEntry(1, 1, scale)
      ..setEntry(2, 2, scale)
      ..setEntry(0, 3, size.width / 2 - p.dx * scale)
      ..setEntry(1, 3, size.height / 2 - p.dy * scale);
  }

  String _label(WorkspaceRecordKind kind) => switch (kind) {
    WorkspaceRecordKind.client => 'GitHub',
    WorkspaceRecordKind.project => 'Work',
    WorkspaceRecordKind.knowledge => 'Knowledge',
  };
  Color _tone(WorkspaceRecordKind kind, BuildContext context) => switch (kind) {
    WorkspaceRecordKind.client => context.appColors.warning,
    WorkspaceRecordKind.project => Theme.of(context).colorScheme.primary,
    WorkspaceRecordKind.knowledge => context.appColors.success,
  };
  @override
  Widget build(BuildContext context) {
    final data = _guard?.isValid == true ? _data : null;
    final records = data?.records ?? const <WorkspaceGraphRecord>[];
    final byId = {for (final r in records) r.id: r};
    final visible = records
        .where((r) => _kind == null || r.kind == _kind)
        .toList();
    final ids = visible.map((r) => r.id).toSet();
    final links = (data?.links ?? const <WorkspaceGraphLink>[])
        .where((l) => ids.contains(l.from) && ids.contains(l.to))
        .toList();
    final selected = ids.contains(_selected)
        ? byId[_selected]
        : visible.firstOrNull;
    final focusedLinks = selected == null
        ? const <WorkspaceGraphLink>[]
        : links
              .where((l) => l.from == selected.id || l.to == selected.id)
              .toList();
    final focusedIds = {
      if (selected != null) selected.id,
      for (final link in focusedLinks) ...[link.from, link.to],
    };
    final focusedRecords = visible
        .where((record) => focusedIds.contains(record.id))
        .toList();
    return LayoutBuilder(
      builder: (context, pageBounds) {
        final pageCompact =
            pageBounds.maxWidth < 780 ||
            pageBounds.maxHeight < 640 ||
            MediaQuery.textScalerOf(context).scale(14) > 19;
        return AppPageScaffold(
          scrollable: pageCompact,
          title: 'Knowledge Graph',
          subtitle: 'Explore relationships across your workspace.',
          actions: [
            if (widget.initial.isNotEmpty && Navigator.canPop(context))
              IconButton(
                tooltip: 'Back to project',
                onPressed: () => Navigator.maybePop(context),
                icon: const Icon(Icons.arrow_back_rounded),
              ),
            if (_query.isNotEmpty || _root != null || _kind != null)
              IconButton(
                tooltip: 'Clear graph filters',
                onPressed: () {
                  _search.clear();
                  _query = '';
                  _kind = null;
                  _load();
                },
                icon: const Icon(Icons.filter_alt_off_outlined),
              ),
            IconButton(
              tooltip: 'Reload graph',
              onPressed: _loading ? null : () => _load(root: _root),
              icon: const WebIcon(Icons.refresh_rounded),
            ),
          ],
          child: LayoutBuilder(
            builder: (context, viewport) {
              final compact = pageCompact;
              Widget fill(Widget widget) => compact
                  ? SizedBox(
                      height: math.max(220.0, pageBounds.maxHeight * .55),
                      child: widget,
                    )
                  : Expanded(child: widget);
              final children = <Widget>[
                if (_loading)
                  fill(const Center(child: CircularProgressIndicator()))
                else if (_error || data == null)
                  fill(
                    Center(
                      child: TextButton(
                        onPressed: () => _load(root: _root),
                        child: const Text('Graph unavailable · Try again'),
                      ),
                    ),
                  )
                else ...[
                  TextField(
                    controller: _search,
                    maxLength: 200,
                    textInputAction: TextInputAction.search,
                    onSubmitted: (value) {
                      _query = value.trim();
                      _load();
                    },
                    decoration: InputDecoration(
                      suffixIcon: IconButton(
                        tooltip: 'Search graph',
                        onPressed: () {
                          _query = _search.text.trim();
                          FocusScope.of(context).unfocus();
                          _load();
                        },
                        icon: const WebIcon(Icons.search),
                      ),
                      counterText: '',
                      isDense: true,
                      hintText: 'Search records, entities or sources',
                      contentPadding: const EdgeInsets.symmetric(
                        vertical: 9,
                        horizontal: 10,
                      ),
                    ),
                  ),
                  if (MediaQuery.viewInsetsOf(context).bottom == 0) ...[
                    if (_root != null)
                      TextButton(
                        onPressed: () => _load(),
                        child: const Text('Back to graph'),
                      ),
                    const SizedBox(height: 4),
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: [
                          ChoiceChip(
                            label: const Text('All'),
                            selected: _kind == null,
                            onSelected: (_) => setState(() {
                              _kind = null;
                              _needsFit = true;
                              _selected = null;
                              _browseRecords = false;
                            }),
                          ),
                          for (final kind in WorkspaceRecordKind.values)
                            Padding(
                              padding: const EdgeInsets.only(left: 5),
                              child: ChoiceChip(
                                label: Text(_label(kind)),
                                selected: _kind == kind,
                                onSelected: (_) => setState(() {
                                  _kind = kind;
                                  _needsFit = true;
                                  _selected = null;
                                  _browseRecords = false;
                                }),
                              ),
                            ),
                        ],
                      ),
                    ),
                    Text(
                      '${visible.length} of ${records.length} records · ${links.length} visible links${data.limited ? ' · Limited snapshot' : ''}${data.partial ? ' · Partial data' : ''}',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                    const SizedBox(height: 6),
                    if (visible.isNotEmpty) ...[
                      Row(
                        children: [
                          Expanded(
                            child: InputDecorator(
                              decoration: const InputDecoration(
                                labelText: 'Focused record',
                                isDense: true,
                              ),
                              child: DropdownButtonHideUnderline(
                                child: DropdownButton<String>(
                                  value: selected?.id,
                                  isExpanded: true,
                                  isDense: true,
                                  items: [
                                    for (final record in visible)
                                      DropdownMenuItem(
                                        value: record.id,
                                        child: Text(
                                          InternalReferenceDisplay.text(
                                            record.title,
                                          ),
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ),
                                  ],
                                  onChanged: (id) {
                                    final record = byId[id];
                                    if (record != null) {
                                      _select(record);
                                      setState(() {
                                        _needsFit = true;
                                        _browseRecords = false;
                                      });
                                    }
                                  },
                                ),
                              ),
                            ),
                          ),
                          if (!compact)
                            IconButton(
                              tooltip: _browseRecords
                                  ? 'Show focused graph'
                                  : 'Browse records',
                              icon: Icon(
                                _browseRecords
                                    ? Icons.account_tree_outlined
                                    : Icons.view_list_outlined,
                              ),
                              onPressed: () => setState(() {
                                _browseRecords = !_browseRecords;
                                _needsFit = true;
                              }),
                            ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      if (selected != null && (!_browseRecords || compact))
                        Wrap(
                          spacing: 8,
                          runSpacing: 2,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Text(
                              '${focusedLinks.length} returned relationships',
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                            TextButton.icon(
                              icon: const Icon(Icons.hub_outlined, size: 16),
                              onPressed: () => _explore(selected),
                              label: const Text('Explore neighbors'),
                            ),
                            TextButton(
                              onPressed: () {
                                final access =
                                    PermissionRuntime.instance.cubit.state;
                                if (_guard?.isValid != true ||
                                    !identical(access.snapshot, widget.access)) {
                                  return;
                                }
                                showModalBottomSheet<void>(
                                  context: context,
                                  isScrollControlled: true,
                                  showDragHandle: true,
                                  builder: (sheetContext) =>
                                      FractionallySizedBox(
                                        heightFactor: .72,
                                        child: SafeArea(
                                          child: PermissionDetailBoundary(
                                            access: access,
                                            child: _inspector(
                                              sheetContext,
                                              selected,
                                              focusedLinks,
                                              byId,
                                              inSheet: true,
                                            ),
                                          ),
                                        ),
                                      ),
                                );
                              },
                              child: const Text('Record details'),
                            ),
                          ],
                        ),
                    ],
                    fill(
                      LayoutBuilder(
                        builder: (context, bounds) {
                          final wide =
                              bounds.maxWidth >= 740 &&
                              MediaQuery.textScalerOf(context).scale(14) <= 18;
                          final browsing =
                              (!compact && _browseRecords) || visible.isEmpty;
                          final canvas = WorkspaceDirectory(
                            title: browsing
                                ? 'Matching records'
                                : 'Relationships',
                            child: browsing
                                ? _recordList(context, visible)
                                : _canvas(
                                    context,
                                    focusedRecords,
                                    focusedLinks,
                                  ),
                          );
                          final inspector = _inspector(
                            context,
                            selected,
                            focusedLinks,
                            byId,
                          );
                          return wide
                              ? Row(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    Expanded(child: canvas),
                                    const SizedBox(width: 10),
                                    SizedBox(
                                      width: (bounds.maxWidth * .32)
                                          .clamp(220.0, 320.0)
                                          .toDouble(),
                                      child: inspector,
                                    ),
                                  ],
                                )
                              : canvas;
                        },
                      ),
                    ),
                    const SizedBox(height: 4),
                    if (focusedLinks.isNotEmpty && !_browseRecords && !compact)
                      Text(
                        'Only returned links are shown · Arrow keys to pan · + / − to zoom',
                        style: Theme.of(context).textTheme.labelSmall,
                      ),
                  ],
                ],
              ];
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: children,
              );
            },
          ),
        );
      },
    );
  }

  Widget _recordList(BuildContext context, List<WorkspaceGraphRecord> records) {
    if (records.isEmpty) {
      return const WorkspaceStatusView(
        title: 'No matching records',
        message:
            'Try another search or record type. Only records you can access are shown.',
        icon: Icons.search_off_rounded,
      );
    }
    final colors = context.appColors;
    return ListView.separated(
      padding: const EdgeInsets.symmetric(vertical: 4),
      itemCount: records.length,
      separatorBuilder: (_, _) => const SizedBox(height: 6),
      itemBuilder: (context, index) {
        final record = records[index];
        return Card(
          margin: EdgeInsets.zero,
          child: ListTile(
            selected: record.id == _selected,
            selectedTileColor: colors.selected,
            leading: Icon(
              Icons.circle_outlined,
              color: _tone(record.kind, context),
            ),
            title: Text(InternalReferenceDisplay.text(record.title)),
            subtitle: Text(
              InternalReferenceDisplay.text(
                '${record.nodeType?.replaceAll('_', ' ') ?? _label(record.kind)} · ${record.subtitle}',
              ),
            ),
            trailing: IconButton(
              tooltip: 'Explore neighbors',
              icon: const Icon(Icons.hub_outlined),
              onPressed: () => _explore(record),
            ),
            onTap: () {
              _select(record);
              setState(() {
                _browseRecords = false;
                _needsFit = true;
              });
            },
          ),
        );
      },
    );
  }

  Widget _canvas(
    BuildContext context,
    List<WorkspaceGraphRecord> records,
    List<WorkspaceGraphLink> links,
  ) {
    final colors = context.appColors;
    // Only node order and connections affect the layout. Selection, theme
    // and viewport changes can use the same immutable set of positions.
    final ids = [for (final record in records) record.id];
    final edges = [for (final link in links) (link.from, link.to)];
    if (!listEquals(ids, _layoutIds) || !listEquals(edges, _layoutEdges)) {
      _layoutIds = ids;
      _layoutEdges = edges;
      _positions = graphPositions(records, links);
      _scene = Size(
        _positions.values.fold(0.0, (v, p) => math.max(v, p.dx + 164)),
        _positions.values.fold(0.0, (v, p) => math.max(v, p.dy + 64)),
      );
    }
    _neighbors = {
      for (final l in links)
        if (l.from == _selected) l.to else if (l.to == _selected) l.from,
    };
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.surface,
        border: Border.all(color: colors.border),
        borderRadius: BorderRadius.circular(12),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: LayoutBuilder(
          builder: (context, bounds) {
            final size = bounds.biggest;
            if (_viewport != size || _needsFit) {
              _viewport = size;
              _needsFit = false;
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (mounted && _viewport == size) _fit(size);
              });
            }
            if (records.isEmpty) {
              return const WorkspaceStatusView(
                title: 'No matching accessible workspace records',
                message:
                    'Try changing your search or record type. Only authorized relationships are shown.',
                icon: Icons.account_tree_outlined,
              );
            }
            return Stack(
              children: [
                Positioned.fill(
                  child: IgnorePointer(
                    child: RepaintBoundary(
                      child: CustomPaint(
                        painter: _GraphGridPainter(
                          colors.borderStrong.withValues(alpha: .45),
                        ),
                      ),
                    ),
                  ),
                ),
                Positioned.fill(
                  child: CallbackShortcuts(
                    bindings: {
                      const SingleActivator(
                        LogicalKeyboardKey.arrowRight,
                      ): () =>
                          _pan(-48, 0),
                      const SingleActivator(LogicalKeyboardKey.arrowLeft): () =>
                          _pan(48, 0),
                      const SingleActivator(LogicalKeyboardKey.arrowUp): () =>
                          _pan(0, 48),
                      const SingleActivator(LogicalKeyboardKey.arrowDown): () =>
                          _pan(0, -48),
                      const SingleActivator(
                        LogicalKeyboardKey.equal,
                        shift: true,
                      ): () =>
                          _zoom(1.25),
                      const SingleActivator(LogicalKeyboardKey.minus): () =>
                          _zoom(.8),
                      const SingleActivator(LogicalKeyboardKey.digit0): () =>
                          _fit(size),
                    },
                    child: Focus(
                      child: InteractiveViewer(
                        transformationController: _transform,
                        constrained: false,
                        minScale: .08,
                        maxScale: 2.5,
                        boundaryMargin: const EdgeInsets.all(double.infinity),
                        child: SizedBox(
                          width: _scene.width,
                          height: _scene.height,
                          child: Stack(
                            children: [
                              Positioned.fill(
                                child: RepaintBoundary(
                                  child: CustomPaint(
                                    painter: _LinksPainter(
                                      links,
                                      _positions,
                                      colors.borderStrong,
                                      Theme.of(context).colorScheme.primary,
                                      _selected,
                                    ),
                                  ),
                                ),
                              ),
                              for (final record in records)
                                Positioned(
                                  left: _point(record).dx - 124,
                                  top: _point(record).dy - 34,
                                  width: 248,
                                  height: 68,
                                  child: _recordCard(context, record),
                                ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                Positioned(
                  top: 4,
                  right: 4,
                  child: Material(
                    color: colors.surface,
                    borderRadius: BorderRadius.circular(9),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          tooltip: 'Zoom in',
                          onPressed: () => _zoom(1.25),
                          icon: const Icon(Icons.add, size: 18),
                        ),
                        IconButton(
                          tooltip: 'Zoom out',
                          onPressed: () => _zoom(.8),
                          icon: const Icon(Icons.remove, size: 18),
                        ),
                        IconButton(
                          tooltip: 'Fit graph',
                          onPressed: () => _fit(size),
                          icon: const Icon(Icons.fit_screen, size: 18),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _recordCard(BuildContext context, WorkspaceGraphRecord record) {
    final colors = context.appColors;
    final tone = _tone(record.kind, context);
    final scale = TextScaler.linear(
      math.min(1.15, MediaQuery.textScalerOf(context).scale(1)),
    );
    return Semantics(
      selected: record.id == _selected,
      button: true,
      child: Material(
        color: record.id == _selected ? colors.selected : colors.surfaceMuted,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
          side: BorderSide(
            color: record.id == _selected || _neighbors.contains(record.id)
                ? tone
                : colors.borderStrong,
            width: record.id == _selected ? 2 : 1,
          ),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: () => _select(record, focus: true),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(
                  record.nodeType?.replaceAll('_', ' ') ?? _label(record.kind),
                  textScaler: scale,
                  style: TextStyle(
                    color: tone,
                    fontSize: 10,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                Text(
                  InternalReferenceDisplay.text(record.title),
                  textScaler: scale,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                Text(
                  InternalReferenceDisplay.text(record.subtitle),
                  textScaler: scale,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 11, color: colors.textSecondary),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _inspector(
    BuildContext context,
    WorkspaceGraphRecord? selected,
    List<WorkspaceGraphLink> links,
    Map<String, WorkspaceGraphRecord> byId, {
    bool inSheet = false,
  }) {
    final colors = context.appColors;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.surface,
        border: Border.all(color: colors.border),
        borderRadius: BorderRadius.circular(12),
      ),
      child: ListView(
        padding: const EdgeInsets.all(12),
        children: [
          Text('Record details', style: context.appText.titleMedium),
          const SizedBox(height: 10),
          if (selected == null)
            const Text('Select a record to inspect its explicit links.')
          else ...[
            Text(
              InternalReferenceDisplay.text(selected.title),
              style: Theme.of(context).textTheme.titleSmall,
            ),
            Text(
              InternalReferenceDisplay.text(selected.subtitle),
              style: Theme.of(context).textTheme.bodySmall,
            ),
            if (selected.connections != null)
              Text('${selected.connections} connections in returned graph'),
            TextButton(
              onPressed: () {
                if (inSheet) Navigator.of(context).pop();
                _explore(selected);
              },
              child: const Text('Explore neighbors'),
            ),
            const Divider(),
            Text('Connected records', style: context.appText.titleSmall),
            if (links.isEmpty)
              const Text('No relationships were returned for this record.'),
            for (final link in links.where(
              (l) => l.from == selected.id || l.to == selected.id,
            ))
              if (byId[link.from == selected.id ? link.to : link.from]
                  case WorkspaceGraphRecord other)
                ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: Text(InternalReferenceDisplay.text(other.title)),
                  subtitle: Text(link.label),
                  trailing: const Icon(Icons.chevron_right, size: 16),
                  onTap: () {
                    if (inSheet) Navigator.of(context).pop();
                    setState(() {
                      _kind = null;
                    });
                    _select(other, focus: true);
                  },
                ),
          ],
        ],
      ),
    );
  }
}

class _GraphGridPainter extends CustomPainter {
  const _GraphGridPainter(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = color;
    for (double x = 12; x < size.width; x += 24) {
      for (double y = 12; y < size.height; y += 24) {
        canvas.drawCircle(Offset(x, y), 1, paint);
      }
    }
  }

  @override
  bool shouldRepaint(covariant _GraphGridPainter oldDelegate) =>
      color != oldDelegate.color;
}

class _LinksPainter extends CustomPainter {
  const _LinksPainter(
    this.links,
    this.positions,
    this.line,
    this.accent,
    this.selected,
  );
  final List<WorkspaceGraphLink> links;
  final Map<String, Offset> positions;
  final Color line, accent;
  final String? selected;
  @override
  void paint(Canvas canvas, Size size) {
    for (final link in links) {
      final a = positions[link.from], b = positions[link.to];
      if (a == null || b == null) continue;
      final vertical = a.dx == b.dx;
      final from = vertical ? (a.dy < b.dy ? a : b) : (a.dx < b.dx ? a : b),
          to = from == a ? b : a;
      final offset = vertical ? const Offset(0, 34) : const Offset(124, 0);
      final start = from + offset, end = to - offset;
      final middle = (start.dx + end.dx) / 2;
      final active = selected == link.from || selected == link.to;
      canvas.drawPath(
        Path()
          ..moveTo(start.dx, start.dy)
          ..cubicTo(middle, start.dy, middle, end.dy, end.dx, end.dy),
        Paint()
          ..color = (active ? accent : line)
          ..style = PaintingStyle.stroke
          ..strokeWidth = (active ? 2 : 1),
      );
    }
  }

  @override
  bool shouldRepaint(covariant _LinksPainter oldDelegate) =>
      !listEquals(oldDelegate.links, links) ||
      !mapEquals(oldDelegate.positions, positions) ||
      oldDelegate.line != line ||
      oldDelegate.accent != accent ||
      oldDelegate.selected != selected;
}

// Group each connected component in breadth-first order, then fill a
// serpentine grid so adjacent rows meet. Positions never imply new edges.
Map<String, Offset> graphPositions(
  List<WorkspaceGraphRecord> records,
  List<WorkspaceGraphLink> links,
) {
  final adjacent = {for (final record in records) record.id: <String>{}};
  for (final link in links) {
    if (!adjacent.containsKey(link.from) || !adjacent.containsKey(link.to)) {
      continue;
    }
    adjacent[link.from]!.add(link.to);
    adjacent[link.to]!.add(link.from);
  }
  final roots = adjacent.keys.toList()
    ..sort((a, b) => adjacent[b]!.length.compareTo(adjacent[a]!.length));
  final seen = <String>{};
  final order = <String>[];
  for (final id in roots) {
    if (!seen.add(id)) continue;
    final queue = [id];
    for (var i = 0; i < queue.length; i++) {
      final next = queue[i];
      order.add(next);
      for (final child in adjacent[next]!) {
        if (seen.add(child)) queue.add(child);
      }
    }
  }
  final cols = math.max(1, math.sqrt(records.length * .72).ceil());
  final points = <String, Offset>{};
  for (var i = 0; i < order.length; i++) {
    final row = i ~/ cols;
    final col = row.isEven ? i % cols : cols - 1 - i % cols;
    points[order[i]] = Offset(164 + col * 304.0, 64 + row * 112.0);
  }
  return points;
}
