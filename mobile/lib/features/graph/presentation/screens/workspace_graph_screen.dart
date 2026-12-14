import 'dart:math' as math;
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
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

  static const _width = 1000.0;
  Offset _point(WorkspaceGraphRecord r) =>
      Offset(166 + 334.0 * r.kind.index, 82 + r.row * 96.0);
  void _fit(Size size) {
    final scale = (size.width / _width).clamp(.25, 1.0).toDouble();
    _transform.value = Matrix4.identity()
      ..setEntry(0, 0, scale)
      ..setEntry(1, 1, scale)
      ..setEntry(2, 2, scale);
  }

  void _zoom(double factor) {
    final size = _viewport;
    if (size == null) return;
    final center = size.center(Offset.zero);
    final scene = _transform.toScene(center);
    final scale = (_transform.value.getMaxScaleOnAxis() * factor)
        .clamp(.25, 2.5)
        .toDouble();
    _transform.value = Matrix4.identity()
      ..setEntry(0, 0, scale)
      ..setEntry(1, 1, scale)
      ..setEntry(2, 2, scale)
      ..setEntry(0, 3, center.dx - scene.dx * scale)
      ..setEntry(1, 3, center.dy - scene.dy * scale);
  }

  void _select(WorkspaceGraphRecord record, {bool focus = false}) {
    setState(() => _selected = record.id);
    final size = _viewport;
    if (!focus || size == null) return;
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
                  final canvas = _browseRecords
                      ? _recordList(context, visible)
                      : _canvas(context, visible, links);
                  final inspector = _inspector(
                    context,
                    selected,
                    data.links,
                    byId,
                  );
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
                                height: math.min(116.0, bounds.maxHeight * .36),
                                child: inspector,
                              ),
                            ],
                          ],
                        );
                },
              ),
            ),
            const SizedBox(height: 4),
            Text(
              'Authorized AI graph · Only returned relationships are shown',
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
              '${record.nodeType ?? _label(record.kind)} Â· ${record.subtitle}',
            ),
            trailing: const Icon(Icons.chevron_right),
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
    final height = records.fold<double>(
      260,
      (h, r) => math.max(h, _point(r).dy + 60),
    );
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
                  child: InteractiveViewer(
                    transformationController: _transform,
                    constrained: false,
                    minScale: .25,
                    maxScale: 2.5,
                    boundaryMargin: const EdgeInsets.all(double.infinity),
                    child: SizedBox(
                      width: _width,
                      height: height,
                      child: Stack(
                        children: [
                          Positioned.fill(
                            child: RepaintBoundary(
                              child: CustomPaint(
                                painter: _LinksPainter(
                                  links,
                                  {for (final r in records) r.id: _point(r)},
                                  colors.borderStrong,
                                  Theme.of(context).colorScheme.primary,
                                  _selected,
                                ),
                              ),
                            ),
                          ),
                          for (final kind in WorkspaceRecordKind.values)
                            Positioned(
                              left: 166 + 334.0 * kind.index - 124,
                              top: 12,
                              width: 248,
                              child: Text(
                                _label(kind).toUpperCase(),
                                style: Theme.of(context).textTheme.labelMedium,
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
                          tooltip: 'Fit width',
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
            color: record.id == _selected ? tone : colors.borderStrong,
          ),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: () => _select(record),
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
                _search.clear();
                _query = '';
                _kind = null;
                _load(root: selected.id);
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
      final from = a.dx < b.dx ? a : b, to = a.dx < b.dx ? b : a;
      final start = from + const Offset(124, 0),
          end = to - const Offset(124, 0);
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
