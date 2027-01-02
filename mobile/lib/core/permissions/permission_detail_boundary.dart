import 'package:material_ui/material_ui.dart';
import 'permission_cubit.dart';
import 'permission_runtime.dart';
import 'permission_state.dart';

class PermissionDetailBoundary extends StatelessWidget {
  const PermissionDetailBoundary({
    super.key,
    required this.access,
    required this.child,
    this.permissions,
  });

  final PermissionState access;
  final Widget child;
  final PermissionCubit? permissions;

  @override
  Widget build(BuildContext context) {
    final cubit = permissions ?? PermissionRuntime.instance.cubit;
    return StreamBuilder<PermissionState>(
      stream: cubit.stream,
      initialData: cubit.state,
      builder: (context, _) {
        // Read current state rather than a queued StreamBuilder snapshot.
        if (identical(cubit.state, access) && access.snapshot != null) {
          return child;
        }
        return Material(
          child: Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.lock_outline, size: 36),
                  const SizedBox(height: 12),
                  const Text(
                    'Access changed. Close this view and reopen it.',
                    textAlign: TextAlign.center,
                  ),
                  TextButton(
                    onPressed: () => Navigator.of(context).maybePop(),
                    child: const Text('Go back'),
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
