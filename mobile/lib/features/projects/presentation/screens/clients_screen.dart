import 'package:syntrace/shared/widgets/design_system/workspace_directory.dart';
import 'package:syntrace/shared/widgets/web_icon.dart';
import 'package:syntrace/shared/widgets/design_system/workspace_record_row.dart';
import 'package:syntrace/shared/widgets/design_system/app_status_badge.dart';
import 'package:syntrace/core/permissions/permission_runtime.dart';
import '../widgets/clients/client_session_boundary.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:syntrace/core/services/current_user_service.dart';
import 'package:syntrace/shared/widgets/layouts/app_page_scaffold.dart';
import '../../data/models/project_client_model.dart';
import '../cubit/clients_cubit.dart';
import '../cubit/clients_state.dart';
import '../widgets/create_project/create_client_dialog.dart';
import '../widgets/clients/client_form_dialog.dart';

class ClientsScreen extends StatelessWidget {
  const ClientsScreen({super.key});
  @override
  Widget build(BuildContext context) => BlocProvider(
    create: (_) => ClientsCubit()..load(),
    child: const _ClientsView(),
  );
}

class _ClientsView extends StatefulWidget {
  const _ClientsView();
  @override
  State<_ClientsView> createState() => _ClientsViewState();
}

class _ClientsViewState extends State<_ClientsView>
    with WidgetsBindingObserver {
  String _query = '';
  ClientStatus? _status;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && mounted) {
      context.read<ClientsCubit>().load();
    }
  }

  Future<void> _open(ProjectClientModel item, bool cached) async {
    final cubit = context.read<ClientsCubit>();
    final session = CurrentUserService.instance.user;
    final expiry = cubit.state.expiresAt;
    if (expiry == null || !DateTime.now().toUtc().isBefore(expiry)) return;
    final guard = captureClientSession();
    ProjectClientModel client = item;
    if (!cached) {
      try {
        client = await cubit.repository.getClientById(item.id);
      } catch (_) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Unable to verify client details.')),
          );
        }
        return;
      }
    }
    if (!mounted ||
        !guard.isValid ||
        CurrentUserService.instance.user != session ||
        cubit.state.clients == null) {
      return;
    }
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => ClientSessionBoundary(
        guard: guard,
        expiresAt: expiry,
        canDisplay: () =>
            !cubit.isClosed &&
            cubit.state.clients?.any((c) => c.id == client.id) == true,
        child: AlertDialog(
          title: Text(client.name),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Status: ${client.status.name}'),
              Text(client.email ?? 'No email'),
              Text(client.phoneNumber ?? 'No phone'),
              if (cached) const Text('Saved data • read only'),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: const Text('Close'),
            ),
            if (!cached &&
                cubit.state.canMutate &&
                PermissionRuntime.instance.cubit.allows('Clients.Update'))
              TextButton(
                onPressed: () async {
                  Navigator.of(dialogContext).pop();
                  if (!mounted || !guard.isValid || !cubit.state.canMutate) {
                    return;
                  }
                  await showDialog<bool>(
                    context: context,
                    barrierDismissible: false,
                    builder: (_) => ClientSessionBoundary(
                      guard: guard,
                      expiresAt: expiry,
                      child: ClientFormDialog(
                        client: client,
                        repository: cubit.repository,
                        canSubmit: () =>
                            guard.isValid &&
                            cubit.state.canMutate &&
                            PermissionRuntime.instance.cubit.allows(
                              'Clients.Update',
                            ),
                      ),
                    ),
                  );
                  if (mounted) await cubit.load();
                },
                child: const Text('Edit'),
              ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => BlocBuilder<ClientsCubit, ClientsState>(
    builder: (context, state) {
      final cubit = context.read<ClientsCubit>();
      final canCreate =
          state.canMutate &&
          PermissionRuntime.instance.cubit.allows('Clients.Create');
      final items = state.clients
          ?.where(
            (c) =>
                (_status == null || c.status == _status) &&
                c.name.toLowerCase().contains(_query.trim().toLowerCase()),
          )
          .toList();
      return AppPageScaffold(
        title: 'Clients',
        subtitle:
            'Client relationships, contact details and connected project portfolio.',
        onRefresh: cubit.load,
        actions: [
          if (MediaQuery.sizeOf(context).width > 760)
            OutlinedButton.icon(
              onPressed: state.loading ? null : cubit.load,
              icon: const WebIcon(Icons.refresh, size: 16),
              label: const Text('Refresh'),
            ),
          if (canCreate)
            FilledButton.icon(
              icon: const WebIcon(Icons.add, size: 17),
              label: const Text('New client'),
              onPressed: () async {
                await CreateClientDialog.show(context);
                if (mounted) await cubit.load();
              },
            ),
        ],
        summary: state.clients != null && MediaQuery.sizeOf(context).width > 760
            ? WorkspaceDirectoryMetrics(
                metrics: [
                  ('All clients', state.clients!.length),
                  for (final status in ClientStatus.values)
                    (
                      status.name[0].toUpperCase() + status.name.substring(1),
                      state.clients!
                          .where((client) => client.status == status)
                          .length,
                    ),
                ],
              )
            : null,
        searchBar: items == null
            ? null
            : TextField(
                onChanged: (v) => setState(() => _query = v),
                decoration: const InputDecoration(
                  hintText: 'Search clients',
                  prefixIcon: WebIcon(Icons.search),
                ),
              ),
        filterBar: items == null
            ? null
            : DropdownButtonFormField<ClientStatus>(
                key: ValueKey(_status),
                initialValue: _status,
                isExpanded: true,
                decoration: const InputDecoration(
                  labelText: 'Status',
                  isDense: true,
                ),
                items: [
                  const DropdownMenuItem<ClientStatus>(
                    value: null,
                    child: Text('All statuses'),
                  ),
                  ...ClientStatus.values.map(
                    (s) => DropdownMenuItem<ClientStatus>(
                      value: s,
                      child: Text(s.name),
                    ),
                  ),
                ],
                onChanged: (v) => setState(() => _status = v),
              ),
        bodySlivers: [
          SliverToBoxAdapter(
            child: Column(
              children: [
                if (state.loading) const LinearProgressIndicator(),
                if (state.cached && items != null)
                  const Padding(
                    padding: EdgeInsets.all(8),
                    child: Text('Saved clients • read only. Refresh to edit.'),
                  ),
                if (state.error != null)
                  const Text('Unable to refresh clients. Try again.'),
              ],
            ),
          ),
          if (items == null || items.isEmpty)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 24),
                child: Center(
                  child: items == null
                      ? (state.loading
                            ? const CircularProgressIndicator()
                            : const Text('Clients unavailable'))
                      : const Text('No matching clients'),
                ),
              ),
            )
          else
            SliverList.builder(
              itemCount: items.length,
              itemBuilder: (context, i) {
                final item = items[i];
                return Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: WorkspaceRecordRow(
                    key: ValueKey(item.id),
                    title: item.name,
                    subtitle:
                        item.email ??
                        item.phoneNumber ??
                        'No contact information',
                    icon: Icons.business_outlined,
                    metadata: item.email != null && item.phoneNumber != null
                        ? Text(
                            item.phoneNumber!,
                            style: Theme.of(context).textTheme.bodySmall,
                          )
                        : null,
                    status: AppStatusBadge(
                      label:
                          item.status.name[0].toUpperCase() +
                          item.status.name.substring(1),
                      showDot: false,
                      tone: switch (item.status) {
                        ClientStatus.active => AppStatusTone.success,
                        ClientStatus.blocked => AppStatusTone.error,
                        ClientStatus.archived => AppStatusTone.neutral,
                      },
                    ),
                    onTap: () => _open(item, state.cached || state.loading),
                  ),
                );
              },
            ),
        ],
      );
    },
  );
}
