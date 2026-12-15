import 'package:flutter/material.dart';
import 'package:syntrace/core/theme/app_theme_extension.dart';

class DashboardHeader extends StatelessWidget {
  final String name;
  final String? companyName;
  const DashboardHeader({super.key, required this.name, this.companyName});

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final text = context.appText;
    final displayName = name.trim();
    final company = companyName?.trim();
    final greeting = displayName.isEmpty || displayName.toLowerCase() == 'user'
        ? 'Welcome back'
        : 'Welcome back, $displayName';

    return LayoutBuilder(
      builder: (context, constraints) {
        final compact = constraints.maxWidth < 600;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: 8,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Icon(
                  Icons.dashboard_outlined,
                  color: Theme.of(context).colorScheme.primary,
                  size: 18,
                ),
                Text(
                  'WORKSPACE OVERVIEW',
                  style: text.labelSmall?.copyWith(
                    letterSpacing: .8,
                    fontWeight: FontWeight.w700,
                    color: colors.textSecondary,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Text(
              greeting,
              style: text.headlineLarge?.copyWith(
                fontSize: compact ? 24 : 32,
                fontWeight: FontWeight.w700,
                letterSpacing: -.7,
                color: colors.textPrimary,
              ),
            ),
            if (company != null && company.isNotEmpty) ...[
              const SizedBox(height: 6),
              Text(
                company,
                style: text.bodyMedium?.copyWith(color: colors.textSecondary),
              ),
            ],
            const SizedBox(height: 8),
            Text(
              'Track delivery, people and knowledge across your workspace.',
              style: text.bodyMedium?.copyWith(color: colors.textSecondary),
            ),
          ],
        );
      },
    );
  }
}
