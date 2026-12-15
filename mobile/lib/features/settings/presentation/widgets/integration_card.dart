import 'package:flutter/material.dart';

import '../../data/models/integration_model.dart';
import 'integration_status_badge.dart';
import 'package:syntrace/core/theme/app_theme_extension.dart';
import 'package:syntrace/shared/widgets/design_system/app_status_badge.dart';

class IntegrationCard extends StatelessWidget {
  final IntegrationModel integration;
  final VoidCallback? onConnect;
  final VoidCallback? onDisconnect;

  const IntegrationCard({
    super.key,
    required this.integration,
    this.onConnect,
    this.onDisconnect,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    final action = _IntegrationAction(
      integration: integration,
      onConnect: onConnect,
      onDisconnect: onDisconnect,
    );
    final identity = Row(
      children: [
        _IntegrationLogo(type: integration.type),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                integration.name,
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 3),
              Text(
                integration.accountName ?? integration.description,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 4),
              if (integration.suspended)
                AppStatusBadge(
                  label: integration.isFromCache
                      ? 'Suspended · Saved'
                      : 'Suspended',
                  tone: integration.isFromCache
                      ? AppStatusTone.neutral
                      : AppStatusTone.warning,
                  icon: Icons.pause_circle_outline,
                )
              else
                IntegrationStatusBadge(
                  status: integration.status,
                  isFromCache: integration.isFromCache,
                ),
            ],
          ),
        ),
      ],
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        final narrow =
            constraints.maxWidth < 520 ||
            MediaQuery.textScalerOf(context).scale(1) > 1.25;
        return Container(
          margin: const EdgeInsets.symmetric(vertical: 4),
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: colors.surface,
            border: Border.all(color: context.appColors.border),
            borderRadius: BorderRadius.circular(16),
          ),
          child: narrow
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    identity,
                    const SizedBox(height: 12),
                    Divider(height: 1, color: context.appColors.border),
                    const SizedBox(height: 12),
                    Align(alignment: Alignment.centerRight, child: action),
                  ],
                )
              : Row(
                  children: [
                    Expanded(child: identity),
                    const SizedBox(width: 8),
                    action,
                  ],
                ),
        );
      },
    );
  }
}

class _IntegrationLogo extends StatelessWidget {
  final IntegrationType type;

  const _IntegrationLogo({required this.type});

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;

    final (icon, color) = switch (type) {
      IntegrationType.jira => (Icons.task_alt_rounded, const Color(0xFF0052CC)),
      IntegrationType.github => (Icons.code_rounded, colors.onSurface),
    };

    return Container(
      width: 36,
      height: 36,
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.07),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Icon(icon, color: color, size: 20),
    );
  }
}

class _IntegrationAction extends StatelessWidget {
  final IntegrationModel integration;
  final VoidCallback? onConnect;
  final VoidCallback? onDisconnect;

  const _IntegrationAction({
    required this.integration,
    this.onConnect,
    this.onDisconnect,
  });

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;

    if (integration.status == IntegrationStatus.connecting) {
      return const SizedBox(
        width: 44,
        height: 44,
        child: Center(
          child: SizedBox(
            width: 17,
            height: 17,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
        ),
      );
    }

    if (!integration.canModify) {
      return Tooltip(
        message: 'Verify connection status before making changes',
        child: Icon(
          Icons.lock_outline_rounded,
          color: colors.onSurfaceVariant,
          size: 19,
        ),
      );
    }

    if (integration.status == IntegrationStatus.connected) {
      if (onDisconnect == null) {
        return const SizedBox.shrink();
      }
      return OutlinedButton(
        onPressed: onDisconnect,
        child: const Text('Disconnect'),
      );
    }

    return FilledButton(onPressed: onConnect, child: const Text('Connect'));
  }
}
