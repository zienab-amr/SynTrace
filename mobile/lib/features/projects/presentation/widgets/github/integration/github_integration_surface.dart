import 'package:material_ui/material_ui.dart';
import 'package:syntrace/core/theme/app_theme_extension.dart';
import 'package:syntrace/core/theme/app_radius.dart';

class GitHubIntegrationSurface extends StatelessWidget {
  final Widget child;
  const GitHubIntegrationSurface({super.key, required this.child});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: theme.colorScheme.surface,
        borderRadius: AppRadius.large,
        border: Border.all(color: context.appColors.border),
      ),
      child: child,
    );
  }
}
