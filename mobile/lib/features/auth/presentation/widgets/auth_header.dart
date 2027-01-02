import 'package:material_ui/material_ui.dart';
import 'package:syntrace/shared/widgets/logo_mark.dart';

class AuthHeader extends StatelessWidget {
  final String title;
  final String subtitle;

  const AuthHeader({super.key, required this.title, required this.subtitle});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        // ═══ Logo ═══
        const LogoMark(size: 48),
        const SizedBox(height: 16),

        // ═══ Title ═══
        Text(
          title,
          textAlign: TextAlign.center,
          style: TextStyle(
            color: theme.colorScheme.onSurface,
            fontSize: MediaQuery.sizeOf(context).width < 390 ? 24 : 28,
            fontWeight: FontWeight.bold,
            letterSpacing: -0.5,
          ),
        ),
        const SizedBox(height: 8),

        // ═══ Subtitle ═══
        Text(
          subtitle,
          textAlign: TextAlign.center,
          style: TextStyle(
            color: theme.colorScheme.onSurfaceVariant,
            fontSize: 14,
            height: 1.4,
          ),
        ),
      ],
    );
  }
}
