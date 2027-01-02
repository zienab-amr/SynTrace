import 'package:syntrace/shared/widgets/design_system/workspace_motion.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:syntrace/core/permissions/permission_runtime.dart';
import 'package:syntrace/core/permissions/permission_state.dart';
import 'package:syntrace/shared/widgets/empty_state_view.dart';
import 'package:syntrace/shared/widgets/workspace_status_view.dart';
import '../../data/repositories/tasks_repository.dart';
import '../cubit/tasks_cubit.dart';
import '../cubit/tasks_state.dart';
import 'package:syntrace/shared/widgets/layouts/app_page_scaffold.dart';
import 'task_card.dart';
import 'task_detail_dialog.dart';
import 'task_filters.dart';

class TasksBrowser extends StatefulWidget {
  const TasksBrowser({
    super.key, this.standalone = false, this.projectFilter,
  });
  final Widget? projectFilter;
  final bool standalone;
  @override
  State<TasksBrowser> createState() => _TasksBrowserState();
}

class _TasksBrowserState extends State<TasksBrowser> {
  final _search = TextEditingController();
  @override
  void initState() {
    super.initState();
    context.read<TasksCubit>().loadTasks();
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  String? _status, _priority;
  List<String> _statuses = [], _priorities = [];

  @override
  Widget build(BuildContext context) {
    final cubit = context.read<TasksCubit>();
    return StreamBuilder<PermissionState>(
      stream: PermissionRuntime.instance.cubit.stream,
      initialData: PermissionRuntime.instance.cubit.state,
      builder: (context, _) {
        final access = PermissionRuntime.instance.cubit.state;
        if (access.snapshot == null) {
          return _page(
            Center(
              child: Text(
                access.status == PermissionStatus.loading
                    ? 'Checking task access…'
                    : 'Task access could not be verified.',
              ),
            ),
          );
        }
        return BlocConsumer<TasksCubit, TasksState>(
          listener: (context, state) {
            if (state is TasksLoaded) {
              _status = state.statusFilter;
              _priority = state.priorityFilter;
              _statuses = {
                ..._statuses,
                ...state.tasks.map((t) => t.status).where((s) => s.isNotEmpty),
              }.toList()..sort();
              _priorities = {
                ..._priorities,
                ...state.tasks
                    .map((t) => t.priority)
                    .where((s) => s.isNotEmpty),
              }.toList()..sort();
            }
            if (state is TasksUnavailable) {
              _statuses = [];
              _priorities = [];
              _status = null;
              _priority = null;
              _search.clear();
            }
          },
          builder: (context, state) {
            final modes = [
              for (final scope in TaskScope.values)
                if ((cubit.projectId == null || scope != TaskScope.mine) &&
                    cubit.canRead(scope))
                  scope,
            ];
            if (!modes.contains(cubit.scope)) {
              return _page(
                const Center(child: Text('Task access is restricted.')),
              );
            }
            if (state is TasksError &&
                cubit.projectId != null &&
                state.isMissingJiraMapping) {
              return _page(_body(context, cubit, state));
            }
            final slivers = <Widget>[
              SliverToBoxAdapter(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: Theme.of(context).colorScheme.surface,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: Theme.of(context).colorScheme.outlineVariant,
                    ),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Wrap(
                          spacing: 8,
                          runSpacing: 4,
                          children: [
                            for (final mode in modes)
                              ChoiceChip(
                                showCheckmark: false,
                                selectedColor: Theme.of(context).colorScheme.primaryContainer,
                                label: Text(switch (mode) {
                                  TaskScope.all => cubit.projectId == null ? 'All Tasks' : 'Project issues',
                                  TaskScope.mine => 'My Tasks',
                                  TaskScope.bugs => 'Bugs',
                                }),
                                selected: cubit.scope == mode,
                                onSelected: (_) {
                                  if (cubit.scope == mode) return;
                                  _search.clear();
                                  _status = null;
                                  _priority = null;
                                  _statuses = [];
                                  _priorities = [];
                                  cubit.setScope(mode);
                                  setState(() {});
                                },
                              ),
                            IconButton(
                              tooltip: 'Refresh tasks',
                              onPressed: cubit.loadTasks,
                              icon: const Icon(Icons.refresh),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        TextField(
                          controller: _search,
                          maxLength: 200,
                          onChanged: cubit.search,
                          decoration: const InputDecoration(
                            prefixIcon: Icon(Icons.search),
                            hintText: 'Search issues',
                            counterText: '',
                          ),
                        ),
                        const SizedBox(height: 8),
                        TaskFilters(
                          statusFilter: _status,
                          priorityFilter: _priority,
                          statuses: _statuses,
                          priorities: _priorities,
                          hasActiveFilters:
                              _search.text.isNotEmpty ||
                              _status != null ||
                              _priority != null,
                          onStatusChanged: (value) {
                            setState(() => _status = value);
                            cubit.setStatusFilter(value);
                          },
                          onPriorityChanged: (value) {
                            setState(() => _priority = value);
                            cubit.setPriorityFilter(value);
                          },
                          onClearAll: () {
                            _search.clear();
                            setState(() {
                              _status = null;
                              _priority = null;
                            });
                            cubit.clearFilters();
                          },
                        ),
                        const SizedBox(height: 8),
                      ],
                    ),
                  ),
                ),
              ),
              const SliverToBoxAdapter(child: SizedBox(height: 12)),
              ..._results(context, cubit, state),
            ];
            if (widget.standalone) {
              return AppPageScaffold(
                title: 'Tasks & bugs',
                subtitle:
                    'Track synchronized Jira issues across your projects.',
                filterBar: widget.projectFilter,
                bodySlivers: slivers,
                onRefresh: cubit.loadTasks,
              );
            }
            return RefreshIndicator(
              onRefresh: cubit.loadTasks,
              child: CustomScrollView(
                physics: const AlwaysScrollableScrollPhysics(),
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                slivers: slivers,
              ),
            );
          },
        );
      },
    );
  }

  Widget _page(Widget child) => widget.standalone
      ? AppPageScaffold(
          title: 'Tasks & bugs',
          subtitle: 'Track synchronized Jira issues across your projects.',
          filterBar: widget.projectFilter,
          scrollable: widget.projectFilter != null,
          child: child,
        )
      : child;

  Widget _body(BuildContext context, TasksCubit cubit, TasksState state) {
    if (state is TasksError) {
      final missingMapping =
          cubit.projectId != null && state.isMissingJiraMapping;

      return WorkspaceStatusView(
        title: missingMapping
            ? 'No Jira project linked'
            : 'Unable to load issues',
        message: missingMapping
            ? 'Link and synchronize a Jira project to see its tasks and bugs here.'
            : 'We could not retrieve your issues. Please try again.',

        icon: missingMapping
            ? Icons.link_off_rounded
            : Icons.cloud_off_outlined,
        isError: !missingMapping,
        actionLabel: missingMapping ? 'Check again' : 'Try again',
        onRetry: cubit.loadTasks,
      );
    }
    if (state is TasksUnavailable) {
      return const Center(
        child: Text('Task access is restricted or unavailable.'),
      );
    }
    if (state is! TasksLoaded) {
      return const Center(child: CircularProgressIndicator());
    }
    return const SizedBox.shrink();
  }

  List<Widget> _results(
    BuildContext context,
    TasksCubit cubit,
    TasksState state,
  ) {
    if (state is! TasksLoaded) {
      return [
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 24),
            child: _body(context, cubit, state),
          ),
        ),
      ];
    }
    final synced = state.lastSyncedAt;
    return [
      SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '${state.totalCount} matching issues${state.syncStatus.trim().isEmpty ? '' : ' · Jira sync: ${state.syncStatus}'}',
                style: Theme.of(context).textTheme.titleSmall,
              ),
              Text(
                synced == null
                    ? 'No successful sync yet.'
                    : 'Last synced: ${DateFormat.yMMMd().add_jm().format(synced.toLocal())}',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ),
        ),
      ),
      if (state.tasks.isEmpty)
        SliverToBoxAdapter(
          child: EmptyStateView(
            icon: Icons.search_off,
            title: 'No matching issues',
            message: synced == null
                ? 'Jira sync data may not be available yet.'
                : 'No issues match the current filters.',
          ),
        )
      else ...[
        const SliverToBoxAdapter(child: TaskColumnHeader()),
        SliverList.builder(
          itemCount: state.tasks.length,
          itemBuilder: (context, index) {
            final task = state.tasks[index];
            return Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: WorkspaceArrival(
                index: index,
                child: TaskCard(
                  task: task,
                  onTap: task.key == null
                      ? null
                      : () => showTaskDetail(context, task.key!),
                ),
              ),
            );
          },
        ),
        SliverToBoxAdapter(
          child: Column(
            children: [
              if (state.moreError != null)
                const Text('Unable to load more issues.'),
              if (state.loadingMore)
                const CircularProgressIndicator()
              else if (state.nextOffset != null)
                TextButton(
                  onPressed: cubit.loadMore,
                  child: Text(
                    state.moreError == null
                        ? 'Load more'
                        : 'Retry loading more',
                  ),
                ),
            ],
          ),
        ),
      ],
    ];
  }
}
