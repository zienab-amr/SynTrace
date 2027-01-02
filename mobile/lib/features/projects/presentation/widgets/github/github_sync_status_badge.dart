import 'package:material_ui/material_ui.dart';
import 'package:syntrace/features/settings/data/models/github_model.dart';
import 'package:syntrace/shared/widgets/design_system/app_status_badge.dart';

class GitHubSyncStatusBadge extends StatelessWidget {
  const GitHubSyncStatusBadge({super.key, required this.status});
  final GitHubSyncStatus status;

  @override
  Widget build(BuildContext context) {
    final (tone, icon) = switch (status) {
      GitHubSyncStatus.notMapped => (
        AppStatusTone.neutral,
        Icons.link_off_rounded,
      ),
      GitHubSyncStatus.pending => (AppStatusTone.info, Icons.sync_rounded),
      GitHubSyncStatus.retrying => (
        AppStatusTone.warning,
        Icons.refresh_rounded,
      ),
      GitHubSyncStatus.synced => (
        AppStatusTone.success,
        Icons.check_circle_outline_rounded,
      ),
      GitHubSyncStatus.unavailable => (
        AppStatusTone.error,
        Icons.error_outline_rounded,
      ),
      GitHubSyncStatus.unknown => (
        AppStatusTone.neutral,
        Icons.help_outline_rounded,
      ),
    };
    return Semantics(
      label: 'GitHub sync status: ${status.label}',
      child: AppStatusBadge(label: status.label, tone: tone, icon: icon),
    );
  }
}
