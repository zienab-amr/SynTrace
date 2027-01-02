import 'package:syntrace/shared/widgets/layouts/directory_search.dart';
import 'package:syntrace/shared/widgets/design_system/workspace_directory.dart';
import 'package:syntrace/shared/widgets/web_icon.dart';
import 'package:syntrace/core/permissions/permission_runtime.dart';
import 'package:syntrace/core/permissions/permission_detail_boundary.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import 'package:syntrace/core/theme/app_colors.dart';
import 'package:syntrace/shared/widgets/layouts/app_page_scaffold.dart';

import '../../data/models/knowledge_source_model.dart';
import '../../data/repositories/meeting_contract_repository.dart';
import '../widgets/list/meeting_filters_button.dart';
import '../cubit/meeting_notes_cubit.dart';
import '../cubit/meeting_notes_state.dart';
import '../widgets/list/meetings_toolbar.dart';
import '../widgets/list/meetings_list.dart';
import '../widgets/shared/meeting_refresh_banner.dart';
import '../widgets/shared/meeting_error_view.dart';

import 'create_meeting_screen.dart';
import 'meeting_contract_screen.dart';
import 'meeting_details_screen.dart';

class MeetingNotesScreen extends StatelessWidget {
  const MeetingNotesScreen({super.key, this.savedOnly = false});
  final bool savedOnly;

  @override
  Widget build(BuildContext context) {
    if (savedOnly || !MeetingContractRepository.enabled) {
      return const _SavedNotes();
    }
    return DefaultTabController(
      length: 2,
      child: WorkspaceDetailScaffold(
        appBar: AppBar(
          title: const Text('Meetings'),
          bottom: const TabBar(
            tabs: [
              Tab(text: 'Project meetings'),
              Tab(text: 'Saved notes'),
            ],
          ),
        ),
        body: TabBarView(
          children: [
            MeetingContractScreen(
              embedded: true,
              access: PermissionRuntime.instance.cubit.state,
            ),
            const _SavedNotes(),
          ],
        ),
      ),
    );
  }
}

class _SavedNotes extends StatefulWidget {
  const _SavedNotes();
  @override
  State<_SavedNotes> createState() => _SavedNotesState();
}

class _SavedNotesState extends State<_SavedNotes> with DirectorySearch<_SavedNotes> {
  String _query = '';

  @override
  String get searchHint => 'Search loaded meeting notes';

  @override
  void searchDirectory(String value) {
    if (mounted && value != _query) setState(() => _query = value);
  }

  @override
  void initState() {
    super.initState();

    final cubit = context.read<MeetingNotesCubit>();

    cubit.loadMeetings();
    cubit.loadClients();
  }

  // ═══════════════════════════════════════════
  // Create Meeting
  // ═══════════════════════════════════════════

  Future<void> _openCreateMeeting() async {
    final cubit = context.read<MeetingNotesCubit>();

    if (!cubit.canCreateSavedNote || cubit.state.isMutating) return;

    final access = PermissionRuntime.instance.cubit.state;
    if (access.snapshot == null) return;
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => PermissionDetailBoundary(
          access: access,
          child: BlocProvider.value(
            value: cubit,
            child: const CreateMeetingScreen(),
          ),
        ),
      ),
    );

    if (!mounted) return;

    await cubit.refreshMeetings();
  }

  // ═══════════════════════════════════════════
  // UI
  // ═══════════════════════════════════════════

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<MeetingNotesCubit, MeetingNotesState>(
      builder: (context, state) {
        final cubit = context.read<MeetingNotesCubit>();
        final clientNames = {
          for (final client in state.clients) client.id: client.name,
        };
        final term = _query.trim().toLowerCase();
        final visible = state.meetings
            .where(
              (note) =>
                  term.isEmpty ||
                  [
                    note.title,
                    note.status.label,
                    note.meetingMode?.name ?? '',
                    note.meetingSourceType?.label ?? '',
                    clientNames[note.clientId] ?? '',
                  ].any((value) => value.toLowerCase().contains(term)),
            )
            .toList();
        final verified =
            !state.isLoading &&
            state.listStatus != MeetingRequestStatus.initial &&
            (state.listStatus != MeetingRequestStatus.failure ||
                state.meetings.isNotEmpty);
        return AppPageScaffold(
          title: 'Meeting notes',
          subtitle: 'Capture, review and manage meeting records.',
          actions: [
            IconButton(
              tooltip: 'Refresh meetings',
              onPressed: state.isRefreshing || state.isMutating
                  ? null
                  : _refresh,
              icon: const WebIcon(Icons.refresh),
            ),
            if (cubit.canCreateSavedNote)
              FilledButton.icon(
                onPressed: state.isMutating ? null : _openCreateMeeting,
                icon: const WebIcon(Icons.add, size: 18),
                label: const Text('New note'),
              ),
          ],
          searchBar: verified && inlineSearch
              ? TextField(
                  controller: directoryController,
                  onChanged: searchDirectory,
                  textInputAction: TextInputAction.search,
                  decoration: InputDecoration(
                    isDense: true,
                    hintText: 'Search loaded meeting notes',
                    prefixIcon: const WebIcon(Icons.search),
                    suffixIcon: term.isEmpty
                        ? null
                        : IconButton(
                            tooltip: 'Clear search',
                            onPressed: () {
                              directoryController.clear();
                              setState(() => _query = '');
                            },
                            icon: const WebIcon(Icons.close),
                          ),
                  ),
                )
              : null,
          summary:
              verified &&
                  !state.hasListRefreshError &&
                  !state.isRefreshing &&
                  MediaQuery.sizeOf(context).width > 760 &&
                  MediaQuery.sizeOf(context).height >= 650
              ? WorkspaceDirectoryMetrics(
                  metrics: [
                    ('Loaded notes', state.meetings.length),
                    (
                      'Processing',
                      state.meetings.where((m) => m.isProcessing).length,
                    ),
                    (
                      'Awaiting review',
                      state.meetings
                          .where(
                            (m) =>
                                m.status ==
                                KnowledgeSourceStatus.awaitingReview,
                          )
                          .length,
                    ),
                    (
                      'Published',
                      state.meetings.where((m) => m.isPublished).length,
                    ),
                  ],
                )
              : null,
          onRefresh: _refresh,
          bodySlivers: [
            if (state.isLoading ||
                state.listStatus == MeetingRequestStatus.initial)
              const SliverToBoxAdapter(
                child: Center(
                  child: CircularProgressIndicator(color: AppColors.primary),
                ),
              )
            else ...[
              SliverToBoxAdapter(
                child: MeetingsToolbar(
                  trailing: MeetingFiltersButton(
                    filters: cubit.filters,
                    onChanged: state.isRefreshing || state.isMutating
                        ? null
                        : (filters) => cubit.applyFilters(filters),
                  ),
                  meetingCount: visible.length,
                  processingCount: visible.where((m) => m.isProcessing).length,
                  hasRefreshError: state.hasListRefreshError,
                  onRefresh: null,
                ),
              ),
              if (state.isRefreshing)
                const SliverToBoxAdapter(
                  child: LinearProgressIndicator(minHeight: 2),
                ),
              if (state.hasListRefreshError)
                SliverToBoxAdapter(
                  child: MeetingRefreshBanner(
                    message: state.listRefreshError!,
                    onRetry: state.isRefreshing || state.isMutating
                        ? null
                        : _refresh,
                  ),
                ),
              const SliverToBoxAdapter(child: SizedBox(height: 8)),
              if (state.listStatus == MeetingRequestStatus.failure &&
                  state.meetings.isEmpty)
                SliverToBoxAdapter(
                  child: MeetingErrorView(
                    message:
                        state.listRefreshError ??
                        state.errorMessage ??
                        'Please check your connection.',
                    onRetry: _refresh,
                  ),
                )
              else if (visible.isEmpty)
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 24),
                    child: Column(
                      children: [
                        Icon(
                          Icons.event_note_outlined,
                          size: 48,
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                        const SizedBox(height: 12),
                        Text(
                          cubit.filters.isActive || term.isNotEmpty
                              ? 'No meeting notes match these filters.'
                              : 'No meeting notes yet',
                          textAlign: TextAlign.center,
                        ),
                        if (cubit.filters.isActive || term.isNotEmpty)
                          TextButton(
                            onPressed: state.isMutating || state.isRefreshing
                                ? null
                                : () {
                                    directoryController.clear();
                                    setState(() => _query = '');
                                    if (cubit.filters.isActive) {
                                      cubit.applyFilters(
                                        const MeetingListFilters(),
                                      );
                                    }
                                  },
                            child: const Text('Clear filters'),
                          ),
                      ],
                    ),
                  ),
                )
              else
                MeetingsList(
                  asSliver: true,
                  meetings: visible,
                  clients: state.clients,
                  enabled: !state.isMutating && !state.isRefreshing,
                  onRefresh: _refresh,
                  onOpen: _openDetails,
                ),
            ],
          ],
        );
      },
    );
  }

  Future<void> _refresh() async {
    final cubit = context.read<MeetingNotesCubit>();
    if (!cubit.state.isMutating) await cubit.refreshMeetings();
  }

  Future<void> _openDetails(String id) async {
    final cubit = context.read<MeetingNotesCubit>();
    if (cubit.state.isMutating || cubit.state.isRefreshing) return;
    final access = PermissionRuntime.instance.cubit.state;
    if (access.snapshot == null) return;
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => PermissionDetailBoundary(
          access: access,
          child: BlocProvider.value(
            value: cubit,
            child: MeetingDetailsScreen(meetingId: id),
          ),
        ),
      ),
    );
    if (!mounted || cubit.isClosed) return;
    cubit.clearSelectedMeeting();
    await cubit.refreshMeetings();
  }
}
