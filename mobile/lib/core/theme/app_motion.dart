import 'package:material_ui/material_ui.dart';

class AppMotion {
  AppMotion._();

  static const Duration instant = Duration(milliseconds: 90);

  static const Duration fast = Duration(milliseconds: 150);

  static const Duration standard = Duration(milliseconds: 210);

  static const Duration slow = Duration(milliseconds: 380);

  static const Duration reveal = Duration(milliseconds: 440);

  static const Duration brandReveal = Duration(milliseconds: 1100);

  static const Curve enter = Cubic(0.22, 1, 0.36, 1);

  static const Curve exit = Curves.easeInCubic;

  static const Curve standardCurve = Curves.easeInOutCubic;

  static Duration resolve(BuildContext context, Duration duration) {
    final reduceMotion =
        MediaQuery.maybeOf(context)?.disableAnimations ?? false;

    return reduceMotion ? Duration.zero : duration;
  }
}
