import 'package:syntrace/shared/widgets/web_icon.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:syntrace/core/permissions/permission_cubit.dart';
import 'package:syntrace/core/router/routes.dart';
import 'package:syntrace/shared/widgets/layouts/app_page_scaffold.dart';
import '../cubit/audit_cubit.dart';
import '../widgets/audit_entry_card.dart';

class AuditScreen extends StatefulWidget {
  const AuditScreen({super.key});
  @override
  State<AuditScreen> createState() => _AuditScreenState();
}

class _AuditScreenState extends State<AuditScreen> {
  bool _failedOnly = false;

  @override
  Widget build(BuildContext context) {
    final allowed = context.watch<PermissionCubit>().state.allows('Audit.Read');
    final cubit = context.read<AuditCubit>();
    return BlocBuilder<AuditCubit, AuditState>(
      builder: (context, state) {
        final items = _failedOnly
            ? state.items
                  .where((e) => e.statusCode < 200 || e.statusCode >= 300)
                  .toList()
            : state.items;
        return AppPageScaffold(
          filterBar: allowed && state.status == AuditStatus.ready
              ? Align(
                  alignment: Alignment.centerLeft,
                  child: FilterChip(
                    label: const Text('Non-2xx in loaded records'),
                    selected: _failedOnly,
                    onSelected: (value) => setState(() => _failedOnly = value),
                  ),
                )
              : null,
          title: 'Audit logs',
          subtitle: 'Workspace operations and authorization changes',
          showBackButton: true,
          maxContentWidth: 960,
          onBack: () {
            if (context.canPop()) {
              context.pop();
            } else {
              context.go(AppRoutes.workspace);
            }
          },
          actions: [
            if (MediaQuery.sizeOf(context).width > 760)
              IconButton(
                tooltip: 'Refresh audit logs',
                onPressed:
                    !allowed ||
                        state.status == AuditStatus.loading ||
                        state.loadingMore
                    ? null
                    : cubit.refresh,
                icon: const WebIcon(Icons.refresh_rounded),
              ),
          ],
          onRefresh: allowed ? cubit.refresh : null,
          bodySlivers: [
            if (!allowed || state.status == AuditStatus.restricted)
              const SliverToBoxAdapter(
                child: Center(child: Text('Audit access is restricted.')),
              )
            else if (state.status == AuditStatus.loading ||
                state.status == AuditStatus.idle)
              const SliverToBoxAdapter(
                child: Center(child: CircularProgressIndicator()),
              )
            else
              SliverList.builder(
                itemCount: items.length + 1,
                itemBuilder: (context, index) {
                  if (index < items.length) {
                    return AuditEntryCard(entry: items[index]);
                  }
                  return Padding(
                    padding: const EdgeInsets.symmetric(vertical: 16),
                    child: Column(
                      children: [
                        if (items.isEmpty && state.items.isNotEmpty)
                          const Text('No matching records in loaded pages.'),
                        if (state.error != null)
                          Text(state.error!, textAlign: TextAlign.center),
                        if (state.status == AuditStatus.failure)
                          TextButton(
                            onPressed: cubit.refresh,
                            child: const Text('Try again'),
                          )
                        else if (state.items.isEmpty)
                          const Text('No audit records available.')
                        else if (state.loadingMore)
                          const CircularProgressIndicator()
                        else if (state.nextBeforeId != null)
                          OutlinedButton(
                            onPressed: cubit.loadMore,
                            child: const Text('Load more'),
                          )
                        else
                          const Text('End of audit records'),
                      ],
                    ),
                  );
                },
              ),
          ],
        );
      },
    );
  }
}
