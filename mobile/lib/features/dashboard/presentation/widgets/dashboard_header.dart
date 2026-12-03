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
    final compact = MediaQuery.sizeOf(context).width <= 760;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'COMPANY WORKSPACE / OVERVIEW',
          style: text.labelSmall?.copyWith(
            fontSize: 10,
            letterSpacing: 1.1,
            color: colors.textSecondary,
          ),
        ),
        SizedBox(height: compact ? 3 : 6),
        Text(
          displayName.isEmpty || displayName.toLowerCase() == 'user'
              ? 'Welcome back'
              : 'Welcome back, $displayName',
          style: text.headlineLarge?.copyWith(
            fontSize: compact ? 23 : 34,
            fontWeight: FontWeight.w700,
            letterSpacing: -1,
            color: colors.textPrimary,
          ),
        ),
        if (company != null && company.isNotEmpty) ...[
          const SizedBox(height: 4),
          Text(
            company,
            style: text.bodySmall?.copyWith(color: colors.textSecondary),
          ),
        ],
        SizedBox(height: compact ? 3 : 6),
        Text(
          compact
              ? 'Your workspace, organized in one place.'
              : 'Your workspace, organized in one place. Jump into any area when you need the full detail.',
          style: text.bodyMedium?.copyWith(
            color: colors.textSecondary,
            fontSize: compact ? 12 : 14,
          ),
        ),
      ],
    );
  }
}
