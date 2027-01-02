import 'package:material_ui/material_ui.dart';

import 'app_colors.dart';

class AppGradients {
  AppGradients._();

  static LinearGradient signature(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return LinearGradient(
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
      colors: isDark
          ? const [
              AppColors.surfaceElevatedDark,
              AppColors.surfaceDark,
              AppColors.backgroundDark,
            ]
          : const [
              AppColors.surfaceElevatedLight,
              AppColors.backgroundLight,
              AppColors.authBackgroundLight,
            ],
    );
  }

  static LinearGradient action(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return LinearGradient(
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
      colors: isDark
          ? const [AppColors.brandBlue, AppColors.brandMint]
          : const [AppColors.primary, AppColors.secondary],
    );
  }

  static RadialGradient ambient(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    return RadialGradient(
      colors: [
        scheme.primary.withValues(alpha: 0.13),
        scheme.primary.withValues(alpha: 0.04),
        Colors.transparent,
      ],
      stops: const [0.0, 0.45, 1.0],
    );
  }
}
