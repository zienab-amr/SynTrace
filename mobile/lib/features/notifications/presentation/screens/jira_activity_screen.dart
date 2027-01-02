import 'package:syntrace/shared/widgets/design_system/workspace_motion.dart';
import 'package:syntrace/shared/widgets/web_icon.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:syntrace/core/router/routes.dart';
import 'package:syntrace/core/permissions/permission_cubit.dart';

import 'package:syntrace/shared/widgets/layouts/app_page_scaffold.dart';

import '../cubit/jira_events_cubit.dart';
import '../cubit/jira_events_state.dart';
import '../widgets/activity_event_tile.dart';
import '../widgets/activity_feedback.dart';

class JiraActivityScreen extends StatelessWidget {
  const JiraActivityScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final access = context.watch<PermissionCubit>().state;
    final jira = access.allows('Tasks.Read');
    final github = access.allows('GitHub.ReadActivity');
    if (!access.allows('Jira.Read') ||
        !access.allows('Projects.Read') ||
        (!jira && !github)) {
      return const AppPageScaffold(
        title: 'Activity',
        child: Center(
          child: Text('Project and provider read access required.'),
        ),
      );
    }
    return AppPageScaffold(
      title: 'Activity',
      subtitle: 'Latest synchronized updates by project',
      onRefresh: () => context.read<JiraEventsCubit>().loadEvents(),
      maxContentWidth: 1040,
      actions: [
        IconButton(
          tooltip: 'Refresh activity',
          icon: const WebIcon(Icons.refresh),
          onPressed: () => context.read<JiraEventsCubit>().loadEvents(),
        ),
      ],
      filterBar: BlocBuilder<JiraEventsCubit, JiraEventsState>(
        builder: (context, state) {
          final cubit = context.read<JiraEventsCubit>();
          return Wrap(
            spacing: 8,
            children: [
              for (final source in <String?>[
                null,
                if (jira) 'jira',
                if (github) 'github',
              ])
                ChoiceChip(
                  showCheckmark: false,
                  selectedColor: Theme.of(context).colorScheme.primaryContainer,
                  label: Text(
                    source == null
                        ? 'All sources'
                        : source == 'jira'
                        ? 'Jira'
                        : 'GitHub',
                  ),
                  selected: cubit.source == source,
                  onSelected: (_) => cubit.filter(source),
                ),
            ],
          );
        },
      ),
      bodySlivers: [
        BlocBuilder<JiraEventsCubit, JiraEventsState>(
          builder: (context, state) {
            final cubit = context.read<JiraEventsCubit>();

            if (state is JiraEventsInitial || state is JiraEventsLoading) {
              return const SliverToBoxAdapter(
                child: Center(
                  child: SizedBox(
                    width: 24,
                    height: 24,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                ),
              );
            }

            if (state is JiraEventsUnavailable) {
              final canReadNotifications = context
                  .watch<PermissionCubit>()
                  .state
                  .allows('Notifications.Read');
              return SliverToBoxAdapter(
                child: Column(
                  children: [
                    const ActivityFeedback(
                      title: 'Workspace activity is not connected',
                      message:
                          'A workspace activity endpoint is not available in this version. Notifications are a separate source of updates.',
                    ),
                    if (canReadNotifications)
                      OutlinedButton.icon(
                        onPressed: () {
                          if (context.read<PermissionCubit>().state.allows(
                            'Notifications.Read',
                          )) {
                            context.push(AppRoutes.notifications);
                          }
                        },
                        icon: const Icon(Icons.notifications_outlined),
                        label: const Text('Open notifications'),
                      ),
                  ],
                ),
              );
            }

            if (state is JiraEventsError) {
              return SliverToBoxAdapter(
                child: ActivityFeedback(
                  title: 'Unable to load activity',
                  message: state.message,
                  onRetry: cubit.loadEvents,
                ),
              );
            }

            if (state is JiraEventsLoaded) {
              if (state.events.isEmpty) {
                return SliverToBoxAdapter(
                  child: ActivityFeedback(
                    title: 'All quiet for now',
                    message: 'New workspace activity will appear here.',
                    onRetry: cubit.loadEvents,
                  ),
                );
              }

              return SliverList.builder(
                itemCount: state.events.length + 1,
                itemBuilder: (context, index) {
                  if (index == state.events.length) {
                    if (state.loading) return const LinearProgressIndicator();
                    if (state.limited) {
                      return const Text(
                        'Showing the latest 600 updates. Filter by source to narrow results.',
                      );
                    }
                    if (state.nextOffset == null) {
                      return const SizedBox.shrink();
                    }
                    return OutlinedButton(
                      onPressed: () => cubit.loadEvents(more: true),
                      child: const Text('Load more'),
                    );
                  }
                  final event = state.events[index];
                  final day = event.timestamp.toLocal();
                  final heading =
                      index == 0 ||
                      !DateUtils.isSameDay(
                        day,
                        state.events[index - 1].timestamp.toLocal(),
                      );
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (heading)
                        Padding(
                          padding: const EdgeInsets.only(top: 14, bottom: 6),
                          child: Semantics(
                            header: true,
                            child: Text(
                              MaterialLocalizations.of(
                                context,
                              ).formatFullDate(day),
                              style: Theme.of(context).textTheme.titleSmall,
                            ),
                          ),
                        ),
                      WorkspaceArrival(
                        key: ValueKey(event.id),
                        index: index,
                        child: Container(
                          margin: const EdgeInsets.only(bottom: 6),
                          decoration: BoxDecoration(
                            color: Theme.of(context).colorScheme.surface,
                            border: Border.all(
                              color: Theme.of(context).colorScheme.outlineVariant,
                            ),
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: ActivityEventTile(event: event),
                        ),
                      ),
                    ],
                  );
                },
              );
            }
            return const SliverToBoxAdapter(child: SizedBox.shrink());
          },
        ),
      ],
    );
  }
}
