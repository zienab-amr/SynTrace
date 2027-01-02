import 'package:syntrace/shared/widgets/layouts/app_page_scaffold.dart';
import 'package:material_ui/material_ui.dart';
import 'package:syntrace/core/theme/app_radius.dart';
import 'package:syntrace/core/theme/app_spacing.dart';
import 'package:syntrace/core/theme/app_theme_extension.dart';

/// Presentation only: the lobby owns access, consent and media lifecycle.
class MeetingLobbyLayout extends StatelessWidget {
  const MeetingLobbyLayout({
    super.key,
    required this.title,
    required this.status,
    required this.description,
    this.preview,
    this.consent,
    this.primaryLabel,
    this.onPrimary,
    this.onCancel,
    this.busy = false,
    this.error,
  });

  final String title;
  final String status;
  final String description;
  final Widget? preview;
  final Widget? consent;
  final String? primaryLabel;
  final VoidCallback? onPrimary;
  final VoidCallback? onCancel;
  final bool busy;
  final String? error;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = context.appColors;
    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth >= 880 &&
            MediaQuery.textScalerOf(context).scale(14) <= 18;
        final inset = wide ? AppSpacing.desktopPage : AppSpacing.lg;
        final header = WorkspaceBanner(
          mark: const Icon(Icons.videocam_outlined),
          caption: status,
          title: title,
          description: description,
        );
        final previewSection = preview == null
            ? null
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'Camera & microphone',
                    style: theme.textTheme.titleMedium,
                  ),
                  const SizedBox(height: AppSpacing.sm),
                  RepaintBoundary(child: preview!),
                ],
              );
        final preferences = Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ?consent,
            if (error != null) ...[
              const SizedBox(height: AppSpacing.md),
              DecoratedBox(
                decoration: BoxDecoration(
                  color: colors.errorSurface,
                  borderRadius: AppRadius.medium,
                ),
                child: Padding(
                  padding: const EdgeInsets.all(AppSpacing.md),
                  child: Text(
                    error!,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colors.error,
                    ),
                  ),
                ),
              ),
            ],
          ],
        );
        return Column(
          children: [
            if (busy) const LinearProgressIndicator(minHeight: 2),
            Expanded(
              child: SingleChildScrollView(
                padding: EdgeInsets.all(inset),
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 1080),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        header,
                        SizedBox(height: wide ? 20 : 12),
                        if (wide && previewSection != null)
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Expanded(flex: 6, child: previewSection),
                              const SizedBox(width: AppSpacing.xxl),
                              Expanded(flex: 4, child: preferences),
                            ],
                          )
                        else ...[
                          if (previewSection != null) ...[
                            previewSection,
                            SizedBox(height: wide ? 20 : 12),
                          ],
                          preferences,
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            ),
            if (primaryLabel != null || onCancel != null)
              DecoratedBox(
                decoration: BoxDecoration(
                  color: colors.surface,
                  border: Border(top: BorderSide(color: colors.border)),
                ),
                child: Center(
                  heightFactor: 1,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 640),
                    child: Padding(
                      padding: EdgeInsets.symmetric(
                        horizontal: inset,
                        vertical: AppSpacing.md,
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (primaryLabel != null)
                            FilledButton.icon(
                              onPressed: busy ? null : onPrimary,
                              icon: const Icon(Icons.arrow_forward_rounded),
                              label: Text(primaryLabel!),
                            ),
                          if (onCancel != null)
                            TextButton(
                              onPressed: busy ? null : onCancel,
                              child: Text(
                                'Cancel meeting',
                                style: TextStyle(color: colors.error),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}
