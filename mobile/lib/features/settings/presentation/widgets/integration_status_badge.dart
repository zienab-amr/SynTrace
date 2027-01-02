import 'package:material_ui/material_ui.dart';
import 'package:syntrace/shared/widgets/design_system/app_status_badge.dart';

import '../../data/models/integration_model.dart';

class IntegrationStatusBadge extends StatelessWidget {
  const IntegrationStatusBadge({
    super.key,
    required this.status,
    this.isFromCache = false,
  });

  final IntegrationStatus status;
  final bool isFromCache;

  @override
  Widget build(BuildContext context) {
    final (label, tone, icon) = switch (status) {
      IntegrationStatus.connected => (
        'Connected',
        AppStatusTone.success,
        Icons.check_circle_outline,
      ),
      IntegrationStatus.connecting => (
        'Connecting',
        AppStatusTone.info,
        Icons.sync_rounded,
      ),
      IntegrationStatus.disconnected => (
        'Not connected',
        AppStatusTone.neutral,
        Icons.link_off_rounded,
      ),
      IntegrationStatus.unknown => (
        'Not verified',
        AppStatusTone.neutral,
        Icons.help_outline_rounded,
      ),
    };
    return AppStatusBadge(
      label: isFromCache ? '$label · Saved' : label,
      tone: isFromCache ? AppStatusTone.neutral : tone,
      icon: isFromCache ? Icons.storage_rounded : icon,
    );
  }
}
