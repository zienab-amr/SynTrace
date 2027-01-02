import 'package:material_ui/material_ui.dart';
import 'package:google_fonts/google_fonts.dart';

class AppTypography {
  AppTypography._();

  static TextTheme apply(TextTheme theme) {
    // google_fonts 6 returns an SDK TextTheme. Only TextStyle is shared
    // between the two design libraries. Resolve each slot just once.
    return theme.copyWith(
      displayLarge: _style(theme.displayLarge),
      displayMedium: _style(theme.displayMedium),
      displaySmall: _style(theme.displaySmall),
      headlineLarge: _style(theme.headlineLarge),
      headlineMedium: _style(theme.headlineMedium),
      headlineSmall: _style(theme.headlineSmall),
      titleLarge: _style(theme.titleLarge),
      titleMedium: _style(theme.titleMedium),
      titleSmall: _style(theme.titleSmall),
      bodyLarge: _style(theme.bodyLarge),
      bodyMedium: _style(theme.bodyMedium),
      bodySmall: _style(theme.bodySmall),
      labelLarge: _style(theme.labelLarge),
      labelMedium: _style(theme.labelMedium),
      labelSmall: _style(theme.labelSmall),
    );
  }

  static TextStyle heading(TextStyle style) {
    return GoogleFonts.dmSans(textStyle: style);
  }

  static TextStyle body(TextStyle style) {
    return GoogleFonts.dmSans(textStyle: style);
  }

  static TextStyle? _style(TextStyle? style) {
    if (style == null) return null;

    return GoogleFonts.dmSans(textStyle: style);
  }
}
