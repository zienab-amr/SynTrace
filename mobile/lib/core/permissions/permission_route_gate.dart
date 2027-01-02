import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:syntrace/core/router/routes.dart';
import 'permission_cubit.dart';
import 'permission_route_policy.dart';
import 'permission_runtime.dart';
import 'permission_state.dart';
import 'package:syntrace/core/cache/cache_authorization_fence.dart';

/// Construct protected page providers only after a valid permission snapshot.
/// When the snapshot is invalidated, remove the page and its local cubits.
class PermissionRouteGate extends StatelessWidget {
  const PermissionRouteGate({
    super.key,
    required this.path,
    required this.builder,
  });

  final String path;
  final WidgetBuilder builder;

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<PermissionCubit, PermissionState>(
      builder: (context, state) {
        final snapshot = state.snapshot;
        if (snapshot != null &&
            PermissionRoutePolicy.canOpen(path, state.allows)) {
          return KeyedSubtree(
            key: ValueKey((
              snapshot.companyId,
              snapshot.employeeId,
              snapshot.revision,
              CacheAuthorizationFence.instance.epoch,
              path,
            )),
            child: builder(context),
          );
        }
        final loading = state.status == PermissionStatus.loading;
        final unavailable = snapshot == null;
        return Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (loading)
                    const CircularProgressIndicator()
                  else
                    Icon(
                      Icons.lock_outline,
                      size: 42,
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  const SizedBox(height: 16),
                  Text(
                    loading
                        ? 'Checking access…'
                        : unavailable
                        ? 'Access could not be verified'
                        : 'Access restricted',
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    loading
                        ? 'Waiting for your current workspace permissions.'
                        : unavailable
                        ? 'Connect to the server and refresh your permissions.'
                        : 'Your current permissions do not allow this feature.',
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 16),
                  if (!loading)
                    OutlinedButton(
                      onPressed: () => PermissionRuntime.instance.refresh(),
                      child: const Text('Refresh access'),
                    ),
                  TextButton(
                    onPressed: () => context.go(AppRoutes.workspace),
                    child: const Text('Back to workspace'),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
