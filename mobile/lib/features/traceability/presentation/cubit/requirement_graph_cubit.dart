import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:syntrace/core/cache/cache_authorization_fence.dart';
import 'package:syntrace/core/cache/cache_session.dart';
import 'package:syntrace/core/permissions/permission_runtime.dart';
import 'package:syntrace/core/services/current_user_service.dart';

import '../../data/requirement_graph_repository.dart';
import '../../data/traceability_repository.dart';
import 'requirement_graph_state.dart';

class RequirementGraphCubit extends Cubit<RequirementGraphState> {
  RequirementGraphCubit({
    required this.projectId,
    required this.requirementId,
    RequirementGraphRepository? repository,
  }) : _repository = repository ?? RequirementGraphRepository(),
       super(const RequirementGraphState()) {
    _permissionSubscription = PermissionRuntime.instance.cubit.stream.listen((
      _,
    ) {
      _invalidate();
    });

    CurrentUserService.instance.userNotifier.addListener(_onSessionChanged);
  }

  final String projectId;
  final String requirementId;
  final RequirementGraphRepository _repository;

  final _generation = CacheSession.instance.generation;
  final _access = PermissionRuntime.instance.cubit.state;

  final _epoch = CacheAuthorizationFence.instance.epoch;

  late final StreamSubscription<dynamic> _permissionSubscription;

  CancelToken? _cancel;
  bool _revoked = false;

  bool get _allowed =>
      !_revoked &&
      !isClosed &&
      !CacheSession.instance.isBlocked &&
      CurrentUserService.instance.user != null &&
      CacheSession.instance.generation == _generation &&
      CacheAuthorizationFence.instance.epoch == _epoch &&
      identical(PermissionRuntime.instance.cubit.state, _access) &&
      TraceabilityRepository.canRead(PermissionRuntime.instance.cubit.allows);

  void _onSessionChanged() {
    if (!_allowed) _invalidate();
  }

  void _invalidate() {
    _revoked = true;
    _cancel?.cancel('Graph access changed.');

    if (!isClosed) {
      emit(
        const RequirementGraphState(
          status: RequirementGraphStatus.restricted,
          message: 'Access changed. Reopen this requirement.',
        ),
      );
    }
  }

  bool _valid(CancelToken token) =>
      _allowed && identical(_cancel, token) && !token.isCancelled;

  Future<void> load() async {
    if (!_allowed) {
      _invalidate();
      return;
    }

    _cancel?.cancel();
    final token = CancelToken();
    _cancel = token;

    emit(const RequirementGraphState(status: RequirementGraphStatus.loading));

    try {
      final graph = await _repository.load(
        projectId: projectId,
        requirementId: requirementId,
        cancelToken: token,
      );

      if (!_valid(token)) return;

      emit(
        RequirementGraphState(
          status: RequirementGraphStatus.ready,
          graph: graph,
          selectedNodeId: graph.rootId,
        ),
      );
    } catch (error) {
      if (!_valid(token)) return;
      _handleFailure(error);
    }
  }

  void selectNode(String id) {
    final graph = state.graph;

    if (!_allowed ||
        graph == null ||
        state.busy ||
        !graph.nodes.containsKey(id)) {
      return;
    }

    emit(
      RequirementGraphState(
        status: RequirementGraphStatus.ready,
        graph: graph,
        selectedNodeId: id,
        depth: state.depth,
        hierarchyLimit: state.hierarchyLimit,
      ),
    );
  }

  Future<void> loadMore(String section) async {
    final graph = state.graph;
    final info = graph?.sections[section];

    if (graph == null || info == null || !info.canLoadMore || state.busy) {
      return;
    }

    await _expand(
      section: section,
      offset: info.nextOffset!,
      limit: info.limit,
      depth: state.depth,
      hierarchyLimit: state.hierarchyLimit,
    );
  }

  Future<void> expandHierarchy() async {
    final info = state.graph?.sections['hierarchy'];

    if (info == null || info.restricted || !info.limited || state.busy) {
      return;
    }

    final depth = state.depth < 5 ? state.depth + 1 : state.depth;

    final limit = state.hierarchyLimit < 50
        ? (state.hierarchyLimit + 10).clamp(20, 50).toInt()
        : state.hierarchyLimit;

    if (depth == state.depth && limit == state.hierarchyLimit) {
      return;
    }

    await _expand(
      section: 'hierarchy',
      offset: 0,
      limit: limit,
      depth: depth,
      hierarchyLimit: limit,
    );
  }

  Future<void> _expand({
    required String section,
    required int offset,
    required int limit,
    required int depth,
    required int hierarchyLimit,
  }) async {
    if (!_allowed) {
      _invalidate();
      return;
    }

    final current = state.graph;
    if (current == null || state.busy) return;

    final selected = state.selectedNodeId;
    final token = CancelToken();

    _cancel?.cancel();
    _cancel = token;

    emit(
      RequirementGraphState(
        status: RequirementGraphStatus.expanding,
        graph: current,
        selectedNodeId: selected,
        depth: state.depth,
        hierarchyLimit: state.hierarchyLimit,
      ),
    );

    try {
      final next = await _repository.load(
        projectId: projectId,
        requirementId: requirementId,
        cancelToken: token,
        section: section,
        offset: offset,
        limit: limit,
        depth: depth,
        expectedGraphRevision: current.graphRevision,
      );

      if (!_valid(token)) return;

      final merged = current.merge(next);

      emit(
        RequirementGraphState(
          status: RequirementGraphStatus.ready,
          graph: merged,
          selectedNodeId: selected ?? merged.rootId,
          depth: depth,
          hierarchyLimit: hierarchyLimit,
        ),
      );
    } catch (error) {
      if (!_valid(token)) return;

      if (error is TraceabilityFailure && error.status == 409) {
        await load();
        return;
      }

      _handleFailure(error);
    }
  }

  void _handleFailure(Object error) {
    if (!_allowed) {
      _invalidate();
      return;
    }

    if (error is TraceabilityFailure &&
        const {401, 403, 404}.contains(error.status)) {
      _revoked = true;
      _cancel?.cancel();

      emit(
        const RequirementGraphState(
          status: RequirementGraphStatus.restricted,
          message: 'Traceability graph is unavailable.',
        ),
      );

      return;
    }

    emit(
      RequirementGraphState(
        status: RequirementGraphStatus.failure,
        message: error is TraceabilityFailure
            ? error.message
            : 'Unable to load traceability graph.',
      ),
    );
  }

  @override
  Future<void> close() async {
    _revoked = true;
    _cancel?.cancel();

    CurrentUserService.instance.userNotifier.removeListener(_onSessionChanged);

    await _permissionSubscription.cancel();

    return super.close();
  }
}
