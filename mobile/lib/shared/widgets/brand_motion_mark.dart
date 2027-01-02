import 'package:material_ui/material_ui.dart';
import 'package:lottie/lottie.dart';
import 'package:syntrace/shared/widgets/logo_mark.dart';

/// Decorative local animation. The real brand mark is always visible.
class BrandMotionMark extends StatelessWidget {
  const BrandMotionMark({super.key, this.size = 116});
  final double size;
  static const asset = 'assets/icons/syntrace_connection.json';

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final theme = Theme.of(context);
    return ExcludeSemantics(
      child: RepaintBoundary(
        child: SizedBox.square(
          dimension: size,
          child: Stack(
            alignment: Alignment.center,
            children: [
              if (!reduceMotion)
                Positioned.fill(
                  child: Lottie.asset(
                    asset,
                    repeat: false,
                    fit: BoxFit.contain,
                    errorBuilder: (context, error, stackTrace) =>
                        const SizedBox.shrink(),
                  ),
                ),
              DecoratedBox(
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: theme.colorScheme.surface,
                  border: Border.all(color: theme.dividerColor),
                ),
                child: Padding(
                  padding: EdgeInsets.all(size * .105),
                  child: LogoMark(size: size * .40),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
