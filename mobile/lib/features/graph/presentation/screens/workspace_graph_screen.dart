import 'dart:math' as math;
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter/services.dart';
import 'package:syntrace/core/cache/cache_authorization_fence.dart';
import 'package:syntrace/core/cache/cache_scope.dart';
import 'package:syntrace/core/cache/cache_session_guard.dart';
import 'package:syntrace/core/permissions/permission_cubit.dart';
import 'package:syntrace/core/permissions/permission_snapshot.dart';
import 'package:syntrace/core/services/current_user_service.dart';
import 'package:syntrace/core/theme/app_theme_extension.dart';
import 'package:syntrace/shared/widgets/layouts/app_page_scaffold.dart';
import 'package:syntrace/shared/widgets/workspace_status_view.dart';
import '../../data/workspace_graph_data.dart';
import '../../data/workspace_graph_repository.dart';

class WorkspaceGraphScreen extends StatelessWidget {
  const WorkspaceGraphScreen({super.key});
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
        return _GraphBody(
          key: ValueKey((
            scope,
            access.revision,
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
  const _GraphBody({super.key, required this.access, required this.scope});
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
        _selected = root;
        _browseRecords = root == null && data.records.length > 40;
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
    setState(() => _selected = record.id);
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
    final anchor = visible
        .where(
          (r) => r.nodeType == 'project' || r.nodeType == 'github_repository',
        )
        .firstOrNull;
    final selected = ids.contains(_selected) ? byId[_selected] : null;
    return AppPageScaffold(
      title: 'Knowledge Graph',
      subtitle: 'AI knowledge graph',
      actions: [
        IconButton(
          tooltip: 'Reload graph',
          onPressed: _loading ? null : () => _load(root: _root),
          icon: const Icon(Icons.refresh_rounded),
        ),
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_loading)
            const Expanded(child: Center(child: CircularProgressIndicator()))
          else if (_error || data == null)
            Expanded(
              child: Center(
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
              decoration: const InputDecoration(
                counterText: '',
                isDense: true,
                hintText: 'Search graph · press Enter',
                prefixIcon: Icon(Icons.search, size: 18),
                contentPadding: EdgeInsets.symmetric(
                  vertical: 9,
                  horizontal: 10,
                ),
              ),
            ),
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
            if (visible.isEmpty)
              const SizedBox.shrink()
            else if (links.isEmpty)
              Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 8),
                    child: Text(
                      'No links returned. Explore neighbors to check a record.',
                    ),
                  ),
                  if (anchor != null && _root == null)
                    TextButton.icon(
                      icon: const Icon(Icons.hub_outlined),
                      onPressed: () => _explore(anchor),
                      label: Text(
                        'Explore ${anchor.title}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
              )
            else
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: () => setState(() {
                    _browseRecords = !_browseRecords;
                    _needsFit = true;
                  }),
                  icon: Icon(
                    _browseRecords
                        ? Icons.account_tree_outlined
                        : Icons.view_list_outlined,
                  ),
                  label: Text(_browseRecords ? 'Show graph' : 'Browse records'),
                ),
              ),
            Expanded(
              child: LayoutBuilder(
                builder: (context, bounds) {
                  final wide = bounds.maxWidth >= 850;
                  final canvas = (_browseRecords || links.isEmpty)
                      ? _recordList(context, visible)
                      : _canvas(context, visible, links);
                  final inspector = _inspector(context, selected, links, byId);
                  return wide
                      ? Row(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Expanded(child: canvas),
                            const SizedBox(width: 10),
                            SizedBox(width: 260, child: inspector),
                          ],
                        )
                      : Column(
                          children: [
                            Expanded(child: canvas),
                            if (selected != null && bounds.maxHeight > 180) ...[
                              const SizedBox(height: 6),
                              SizedBox(
                                height: math.min(190.0, bounds.maxHeight * .43),
                                child: inspector,
                              ),
                            ],
                          ],
                        );
                },
              ),
            ),
            const SizedBox(height: 4),
            if (links.isNotEmpty && !_browseRecords)
              Text(
                'Only returned links are shown · Arrow keys to pan · + / − to zoom',
                style: Theme.of(context).textTheme.labelSmall,
              ),
          ],
        ],
      ),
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
            title: Text(record.title),
            subtitle: Text(
              '${record.nodeType ?? _label(record.kind)} · ${record.subtitle}',
            ),
            trailing: IconButton(
              tooltip: 'Explore neighbors',
              icon: const Icon(Icons.hub_outlined),
              onPressed: () => _explore(record),
            ),
            onTap: () => _select(record),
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
    _positions = graphPositions(records, links);
    _scene = Size(
      _positions.values.fold(0.0, (v, p) => math.max(v, p.dx + 164)),
      _positions.values.fold(0.0, (v, p) => math.max(v, p.dy + 64)),
    );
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
                                      {
                                        for (final r in records)
                                          r.id: _point(r),
                                      },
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
                  record.title,
                  textScaler: scale,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                Text(
                  record.subtitle,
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
    Map<String, WorkspaceGraphRecord> byId,
  ) {
    final colors = context.appColors;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.surface,
        border: Border.all(color: colors.border),
        borderRadius: BorderRadius.circular(12),
      ),
      child: ListView(
        padding: const EdgeInsets.all(9),
        children: [
          if (selected == null)
            const Text('Select a record to inspect its explicit links.')
          else ...[
            Text(selected.title, style: Theme.of(context).textTheme.titleSmall),
            Text(
              selected.subtitle,
              style: Theme.of(context).textTheme.bodySmall,
            ),
            if (selected.connections != null)
              Text('${selected.connections} connections in returned graph'),
            TextButton(
              onPressed: () {
                _explore(selected);
              },
              child: const Text('Explore neighbors'),
            ),
            const SizedBox(height: 6),
            for (final link in links.where(
              (l) => l.from == selected.id || l.to == selected.id,
            ))
              if (byId[link.from == selected.id ? link.to : link.from]
                  case WorkspaceGraphRecord other)
                ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: Text(other.title),
                  subtitle: Text(link.label),
                  trailing: const Icon(Icons.chevron_right, size: 16),
                  onTap: () {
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
      oldDelegate.links != links ||
      oldDelegate.positions != positions ||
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
