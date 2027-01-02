import 'package:syntrace/shared/widgets/layouts/project_workflow_screen.dart';
import 'dart:async';

import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:syntrace/core/permissions/permission_cubit.dart';
import 'package:syntrace/core/permissions/permission_runtime.dart';
import 'package:syntrace/core/permissions/permission_state.dart';
import 'package:syntrace/shared/widgets/layouts/app_page_scaffold.dart';
import 'package:syntrace/shared/widgets/layouts/compact_refresh_list.dart';

import '../../../data/knowledge/project_knowledge_policy.dart';
import '../../../data/models/project_client_model.dart';
import '../../../data/models/project_api_model.dart';
import '../../../data/project_clients_repository.dart';
import 'project_knowledge_section.dart';

class KnowledgeLibraryScreen extends StatelessWidget {
  const KnowledgeLibraryScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final access = context.watch<PermissionCubit>().state;
    return AppPageScaffold(
      title: 'Knowledge sources',
      subtitle: access.allows('Projects.Read')
          ? 'Browse project sources or unassigned client documents.'
          : 'Client sources awaiting project assignment',
      showBackButton: true,
      bodySlivers: [
        SliverLayoutBuilder(
          builder: (context, bounds) {
            final remaining = bounds.viewportMainAxisExtent - bounds.precedingScrollExtent;
            return SliverToBoxAdapter(
              child: SizedBox(
                // Keep the form scrollable in landscape and with a keyboard.
                height: remaining < 340 ? 340 : remaining,
                child: access.snapshot == null ||
                        !ProjectKnowledgePolicy.canOpenLibrary(
                          access.allows, access.isCompanyManager,
                        )
                    ? const Center(child: Text('Knowledge access is restricted.'))
                    : _LibraryContent(key: ObjectKey(access), access: access),
              ),
            );
          },
        ),
      ],
    );
  }
}

class _LibraryContent extends StatefulWidget {
  const _LibraryContent({super.key, required this.access});
  final PermissionState access;
  @override
  State<_LibraryContent> createState() => _LibraryContentState();
}

class _LibraryContentState extends State<_LibraryContent> {
  final _cancel = CancelToken();
  final _repository = ProjectClientsRepository();
  List<ProjectClientModel> _clients = const [];
  String? _clientId;
  ProjectApiModel? _project;

  Future<void> _chooseProject() async {
    final choice = await chooseWorkspaceProject(context, requireClient: true);
    if (!_valid || choice == null) return;
    setState(() => _project = choice);
  }
  String? _error;
  bool _loading = false;
  bool get _valid =>
      mounted &&
      !_cancel.isCancelled &&
      identical(PermissionRuntime.instance.cubit.state, widget.access) &&
      widget.access.snapshot != null &&
      ProjectKnowledgePolicy.canOpenLibrary(
        widget.access.allows,
        widget.access.isCompanyManager,
      );

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    _cancel.cancel('Library closed');
    super.dispose();
  }

  Future<void> _load() async {
    if (!_valid || _loading) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final clients = await _repository.getClients(cancelToken: _cancel);
      if (!_valid) return;
      setState(() {
        _clients = clients;
        if (!clients.any((client) => client.id == _clientId)) {
          _clientId = null;
        }
      });
    } catch (_) {
      if (_valid) {
        setState(() {
          _clients = const [];
          _clientId = null;
          _error = 'Unable to load clients. Pull down to retry.';
        });
      }
    } finally {
      if (_valid) setState(() => _loading = false);
    }
  }

  Future<bool> _refreshSelectedClient() async {
    final selected = _clientId;
    if (!_valid || _loading || selected == null) return false;
    await _load();
    return _valid && _error == null && _clientId == selected;
  }

  @override
  Widget build(BuildContext context) {
    if (!_valid) return const Center(child: Text('Access changed.'));
    final project = _project;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (project != null)
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: _chooseProject,
                  child: Row(
                    children: [
                      const Icon(Icons.folder_outlined, size: 18),
                      const SizedBox(width: 8),
                      Expanded(child: Text(project.name, maxLines: 1,
                        overflow: TextOverflow.ellipsis)),
                      const Icon(Icons.expand_more_rounded),
                    ],
                  ),
                ),
              ),
              IconButton(
                tooltip: 'Back to unassigned client sources',
                onPressed: () => setState(() => _project = null),
                icon: const Icon(Icons.close),
              ),
            ],
          )
        else
          Row(
            children: [
              Expanded(
                child: InputDecorator(
                  decoration: const InputDecoration(
                    labelText: 'Client',
                    prefixIcon: Icon(Icons.business_outlined),
                    isDense: true,
                  ),
                  child: DropdownButton<String>(
                    underline: const SizedBox.shrink(),
                    isDense: true,
                    isExpanded: true,
                    itemHeight: null,
                    value: _clientId,
                    hint: const Text('Select client', overflow: TextOverflow.ellipsis),
                    items: [
                      for (final client in _clients)
                        DropdownMenuItem(
                          value: client.id,
                          child: Text(client.name, overflow: TextOverflow.ellipsis),
                        ),
                    ],
                    onChanged: _loading
                        ? null
                        : (value) => setState(() => _clientId = value),
                  ),
                ),
              ),
              if (widget.access.allows('Projects.Read'))
                IconButton.filledTonal(
                  tooltip: 'Browse project sources',
                  icon: const Icon(Icons.folder_open_outlined),
                  onPressed: _chooseProject,
                ),
              IconButton(
                tooltip: 'Refresh clients',
                onPressed: _loading ? null : _load,
                icon: const Icon(Icons.refresh),
              ),
            ],
          ),
        const SizedBox(height: 6),
        Expanded(
          child: project != null
              ? ProjectKnowledgeSection(
                  key: ValueKey((project.id, project.clientId)),
                  projectId: project.id,
                  includeMeetingNotes: true,
                  clientId: project.clientId,
                )
              : _clientId == null
              ? CompactRefreshList(
                  onRefresh: _load,
                  itemCount: 0,
                  itemBuilder: (context, index) => const SizedBox.shrink(),
                  empty: _loading
                      ? const CircularProgressIndicator()
                      : Text(
                          _error ??
                              (_clients.isEmpty
                                  ? 'No accessible clients.'
                                  : widget.access.allows('Projects.Read')
                                  ? 'Select a client for unassigned sources or tap the folder to choose a project.'
                                  : 'Choose a client to view unassigned knowledge.'),
                          textAlign: TextAlign.center,
                        ),
                )
              : ProjectKnowledgeSection(
                  key: ValueKey(_clientId),
                  projectId: null,
                  clientId: _clientId!,
                  onRefreshClients: _refreshSelectedClient,
                ),
        ),
      ],
    );
  }
}
