import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:syntrace/core/permissions/permission_cubit.dart';
import 'package:syntrace/core/router/routes.dart';
import 'package:syntrace/shared/widgets/layouts/app_page_scaffold.dart';
import '../cubit/audit_cubit.dart';
import '../widgets/audit_entry_card.dart';

class AuditScreen extends StatelessWidget {
  const AuditScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final allowed = context.watch<PermissionCubit>().state.allows('Audit.Read');
    final cubit = context.read<AuditCubit>();
    return BlocBuilder<AuditCubit, AuditState>(
      builder: (context, state) {
        return AppPageScaffold(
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
                icon: const Icon(Icons.refresh_rounded),
              ),
          ],
          child: !allowed || state.status == AuditStatus.restricted
              ? const Center(child: Text('Audit access is restricted.'))
              : state.status == AuditStatus.loading ||
                    state.status == AuditStatus.idle
              ? const Center(child: CircularProgressIndicator())
              : RefreshIndicator(
                  onRefresh: cubit.refresh,
                  child: ListView.builder(
                    physics: const AlwaysScrollableScrollPhysics(),
                    itemCount: state.items.length + 1,
                    itemBuilder: (context, index) {
                      if (index < state.items.length) {
                        return AuditEntryCard(entry: state.items[index]);
                      }
                      return Padding(
                        padding: const EdgeInsets.symmetric(vertical: 16),
                        child: Column(
                          children: [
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
                ),
        );
      },
    );
  }
}
