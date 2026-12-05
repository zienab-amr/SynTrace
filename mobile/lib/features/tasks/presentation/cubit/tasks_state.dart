import 'package:syntrace/core/state/base_state.dart';
import 'package:syntrace/features/tasks/data/models/task_model.dart';

abstract class TasksState extends BaseState {
  const TasksState();
}

class TasksInitial extends TasksState {
  const TasksInitial();
}

class TasksLoading extends TasksState {
  const TasksLoading();
}

class TasksUnavailable extends TasksState {
  const TasksUnavailable();
}

class TasksLoaded extends TasksState {
  const TasksLoaded({
    required this.tasks,
    required this.totalCount,
    required this.syncStatus,
    this.lastSyncedAt,
    this.nextOffset,
    this.searchQuery = '',
    this.statusFilter,
    this.priorityFilter,
    this.loadingMore = false,
    this.moreError,
  });
  final List<TaskModel> tasks;
  final int totalCount;
  final int? nextOffset;
  final String syncStatus, searchQuery;
  final DateTime? lastSyncedAt;
  final String? statusFilter, priorityFilter, moreError;
  final bool loadingMore;
  bool get hasActiveFilters =>
      searchQuery.isNotEmpty || statusFilter != null || priorityFilter != null;
  TasksLoaded withPaging({required bool loadingMore, String? moreError}) =>
      TasksLoaded(
        tasks: tasks,
        totalCount: totalCount,
        syncStatus: syncStatus,
        lastSyncedAt: lastSyncedAt,
        nextOffset: nextOffset,
        searchQuery: searchQuery,
        statusFilter: statusFilter,
        priorityFilter: priorityFilter,
        loadingMore: loadingMore,
        moreError: moreError,
      );
  @override
  List<Object?> get props => [
    tasks,
    totalCount,
    nextOffset,
    syncStatus,
    lastSyncedAt,
    searchQuery,
    statusFilter,
    priorityFilter,
    loadingMore,
    moreError,
  ];
}

class TasksError extends TasksState {
  const TasksError(this.message);
  final String message;
  @override
  List<Object?> get props => [message];
}
