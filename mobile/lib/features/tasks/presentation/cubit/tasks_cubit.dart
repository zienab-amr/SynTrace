import 'dart:async';
import 'package:dio/dio.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:syntrace/core/permissions/permission_runtime.dart';
import 'package:syntrace/core/permissions/permission_state.dart';
import '../../data/repositories/tasks_repository.dart';
import 'tasks_state.dart';

class TasksCubit extends Cubit<TasksState> {
  TasksCubit({
    TasksRepository? repository,
    this.projectId,
    TaskScope scope = TaskScope.all,
    String? status,
  }) : _repository = repository ?? TasksRepository(),
       _scope = scope,
       _status = status,
       super(const TasksInitial()) {
    _access = PermissionRuntime.instance.cubit.stream.listen(_onAccess);
  }
  final TasksRepository _repository;
  final String? projectId;
  late final StreamSubscription<PermissionState> _access;
  TaskScope _scope;
  String _search = '';
  String? _status, _priority;
  CancelToken? _token;
  Timer? _debounce;
  int _version = 0;
  TaskScope get scope => _scope;
  bool canRead(TaskScope scope) => TasksRepository.canRead(
    PermissionRuntime.instance.cubit.state.allows,
    scope,
  );

  void _cancel() {
    _version++;
    _debounce?.cancel();
    _token?.cancel('Task request superseded');
  }

  void _onAccess(PermissionState access) {
    _cancel();
    if (isClosed) return;
    _search = '';
    _status = null;
    _priority = null;
    emit(const TasksUnavailable());
    if (access.snapshot != null) unawaited(loadTasks());
  }

  void setScope(TaskScope value) {
    if (value == _scope ||
        !canRead(value) ||
        (projectId != null && value == TaskScope.mine)) {
      return;
    }
    _scope = value;
    _search = '';
    _status = null;
    _priority = null;
    unawaited(loadTasks());
  }

  Future<void> loadTasks() async {
    _cancel();
    if (isClosed) return;
    if (!canRead(_scope) && projectId == null && canRead(TaskScope.mine)) {
      _scope = TaskScope.mine;
    }
    if (!canRead(_scope)) {
      emit(const TasksUnavailable());
      return;
    }
    emit(const TasksLoading());
    await _fetch();
  }

  Future<void> loadMore() async {
    final previous = state;
    if (previous is! TasksLoaded ||
        previous.loadingMore ||
        previous.nextOffset == null) {
      return;
    }
    _cancel();
    emit(previous.withPaging(loadingMore: true));
    await _fetch(previous: previous);
  }

  Future<void> _fetch({TasksLoaded? previous}) async {
    final version = _version;
    final token = CancelToken();
    _token = token;
    final access = PermissionRuntime.instance.cubit.state;
    bool current() =>
        !isClosed &&
        version == _version &&
        !token.isCancelled &&
        identical(access, PermissionRuntime.instance.cubit.state) &&
        canRead(_scope);
    try {
      final page = await _repository.list(
        scope: _scope,
        projectId: projectId,
        offset: previous?.nextOffset ?? 0,
        search: _search,
        status: _status,
        priority: _priority,
        token: token,
      );
      if (!current()) return;
      final seen = <String>{};
      final items = [
        ...?previous?.tasks,
        ...page.items,
      ].where((item) => seen.add(item.id)).toList();
      emit(
        TasksLoaded(
          tasks: List.unmodifiable(items),
          totalCount: page.totalCount,
          nextOffset: page.nextOffset,
          syncStatus: page.syncStatus,
          lastSyncedAt: page.lastSyncedAt,
          searchQuery: _search,
          statusFilter: _status,
          priorityFilter: _priority,
        ),
      );
    } catch (error) {
      if (!current()) return;
      final message = error is TasksFailure
          ? error.message
          : 'Task data could not be loaded.';
      if (previous != null) {
        emit(previous.withPaging(loadingMore: false, moreError: message));
      } else {
        emit(
          TasksError(
            message,
            status: error is TasksFailure ? error.status : null,
            code: error is TasksFailure ? error.code : null,
            traceId: error is TasksFailure ? error.traceId : null,
          ),
        );
      }
    }
  }

  void search(String query) {
    _search = query;
    _cancel();
    if (isClosed) return;
    emit(const TasksLoading());
    _debounce = Timer(
      const Duration(milliseconds: 350),
      () => unawaited(loadTasks()),
    );
  }

  void setStatusFilter(String? status) {
    _status = status;
    unawaited(loadTasks());
  }

  void setPriorityFilter(String? priority) {
    _priority = priority;
    unawaited(loadTasks());
  }

  void clearFilters() {
    _search = '';
    _status = null;
    _priority = null;
    unawaited(loadTasks());
  }

  @override
  Future<void> close() async {
    _cancel();
    await _access.cancel();
    await super.close();
  }
}
