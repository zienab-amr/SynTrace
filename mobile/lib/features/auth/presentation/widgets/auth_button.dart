import 'package:material_ui/material_ui.dart';
import 'package:syntrace/core/theme/app_colors.dart';

class AuthButton extends StatelessWidget {
  final String label;
  final VoidCallback? onPressed;
  final bool isLoading;
  const AuthButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.isLoading = false,
  });
  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final enabled = !isLoading && onPressed != null;
    final foreground = dark ? AppColors.onBrandAccent : Colors.white;
    final accent = dark ? AppColors.brandBlue : AppColors.primary;
    final secondary = dark ? AppColors.brandMint : AppColors.secondary;
    return Semantics(
      button: true,
      enabled: enabled,
      child: SizedBox(
        width: double.infinity,
        height: 50,
        child: Material(
          borderRadius: BorderRadius.circular(12),
          clipBehavior: Clip.antiAlias,
          color: Colors.transparent,
          child: Ink(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                colors: [
                  accent.withValues(alpha: enabled || isLoading ? 1 : .55),
                  secondary.withValues(alpha: enabled || isLoading ? 1 : .55),
                ],
              ),
            ),
            child: InkWell(
              onTap: enabled ? onPressed : null,
              child: Center(
                child: isLoading
                    ? SizedBox.square(
                        dimension: 18,
                        child: CircularProgressIndicator(
                          color: foreground,
                          strokeWidth: 2.4,
                        ),
                      )
                    : Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Flexible(
                              child: Text(
                                label,
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  color: foreground,
                                  fontSize: 15.5,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                            const SizedBox(width: 9),
                            Icon(
                              Icons.arrow_forward,
                              size: 19,
                              color: foreground,
                            ),
                          ],
                        ),
                      ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
