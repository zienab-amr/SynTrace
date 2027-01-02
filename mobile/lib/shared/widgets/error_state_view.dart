import 'package:material_ui/material_ui.dart';

import 'design_system/workspace_state_notice.dart';

class ErrorStateView extends StatelessWidget {
  final String message;
  final VoidCallback? onRetry;
  final IconData icon;

  const ErrorStateView({
    super.key,
    required this.message,
    this.onRetry,
    this.icon = Icons.error_outline,
  });

  @override
  Widget build(BuildContext context) => WorkspaceStateNotice(
    icon: icon,
    message: message,
    actionLabel: 'Retry',
    onAction: onRetry,
    isError: true,
  );
}
