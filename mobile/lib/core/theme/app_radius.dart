import 'package:material_ui/material_ui.dart';

class AppRadius {
  AppRadius._();

  static const double xs = 4;
  static const double sm = 9;
  static const double md = 12;
  static const double lg = 14;
  static const double xl = 20;
  static const double xxl = 20;
  static const double full = 999;

  static const BorderRadius small = BorderRadius.all(Radius.circular(sm));

  static const BorderRadius medium = BorderRadius.all(Radius.circular(md));

  static const BorderRadius large = BorderRadius.all(Radius.circular(lg));

  static const BorderRadius extraLarge = BorderRadius.all(Radius.circular(xl));

  static const BorderRadius pill = BorderRadius.all(Radius.circular(full));
}
