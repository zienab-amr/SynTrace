import 'package:material_ui/material_ui.dart';

class AppColors {
  AppColors._();

  // ─── Brand ──────────────────────────────

  static const Color primary = Color(0xFF0A79AB);
  static const Color primaryDark = Color(0xFF08688F);
  static const Color primaryLight = Color(0xFF31B9FF);

  static const Color actionLight = primary;
  static const Color actionDark = primaryLight;

  static const Color secondary = Color(0xFF16B985);
  static const Color secondaryDark = Color(0xFF0AAB80);
  static const Color secondaryLight = Color(0xFF20DDA8);

  // ─── Web workspace / light ────────────────────

  static const Color backgroundLight = Color(0xFFF4F8FD);
  static const Color surfaceLight = Color(0xFFFFFFFF);
  static const Color surfaceMutedLight = Color(0xFFF5F9FE);
  static const Color surfaceElevatedLight = Color(0xFFEAF3FC);

  static const Color textPrimaryLight = Color(0xFF142944);
  static const Color textSecondaryLight = Color(0xFF50647D);
  static const Color textMutedLight = Color(0xFF7589A2);

  static const Color borderLight = Color(0x1F1C4270);
  static const Color borderStrongLight = Color(0x381C4270);

  static const Color selectedLight = Color(0xFFE6F1FF);

  // ─── Web workspace / dark ─────────────────────

  static const Color backgroundDark = Color(0xFF071329);
  static const Color surfaceDark = Color(0xFF0E203E);
  static const Color surfaceMutedDark = Color(0xFF122847);
  static const Color surfaceElevatedDark = Color(0xFF193452);

  static const Color textPrimaryDark = Color(0xFFF0F7FF);
  static const Color textSecondaryDark = Color(0xFFB4C4D9);
  static const Color textMutedDark = Color(0xFF8196B2);

  static const Color borderDark = Color(0x24AECDEE);
  static const Color borderStrongDark = Color(0x40AECDEE);

  static const Color selectedDark = Color(0xFF163858);

  // ─── Semantic ───────────────────────────

  static const Color success = Color(0xFF16B985);
  static const Color warning = Color(0xFFBD811E);
  static const Color error = Color(0xFFC93636);
  static const Color info = Color(0xFF168FD2);

  static const Color successLightForeground = Color(0xFF0A8565);
  static const Color warningLightForeground = Color(0xFF97610E);
  static const Color errorLightForeground = Color(0xFFC93636);

  static const Color successDarkForeground = Color(0xFF20DDA8);
  static const Color warningDarkForeground = Color(0xFFF0B45C);
  static const Color errorDarkForeground = Color(0xFFFF8A8A);

  static const Color successSurfaceLight = Color(0xFFE5F8F1);
  static const Color warningSurfaceLight = Color(0xFFFFF4E1);
  static const Color errorSurfaceLight = Color(0xFFFCECEC);
  static const Color infoSurfaceLight = Color(0xFFE8F3FF);

  static const Color successSurfaceDark = Color(0xFF123D3D);
  static const Color warningSurfaceDark = Color(0xFF3B3440);
  static const Color errorSurfaceDark = Color(0xFF35283D);
  static const Color infoSurfaceDark = Color(0xFF193452);

  // Web executive shell stays navy in both themes.
  static const Color brandNavy = Color(0xFF071329);
  static const Color brandBlue = Color(0xFF31B9FF);
  static const Color brandMint = Color(0xFF20DDA8);
  static const Color brandIce = Color(0xFFF0F7FF);
  static const Color railDark = Color(0xFF0A1930);
  static const Color railLight = Color(0xFF081B36);
  static const Color railText = Color(0xFFB4C6DF);
  static const Color railMuted = Color(0xFF8FA8C9);
  static const Color railActiveText = Color(0xFFF4FAFF);
  static const Color railActiveIcon = Color(0xFF31C4FF);
  static const Color railBorder = Color(0x1AFFFFFF);
  static const Color railSelected = Color(0x1F31B9FF);
  static const Color railHover = Color(0x0EFFFFFF);
  static const Color railControl = Color(0x12FFFFFF);
  static const Color profileSurface = Color(0xFF17365C);
  static const Color authBackgroundLight = Color(0xFFEBF5FF);
  static const Color authBackgroundDark = brandNavy;
  static const Color authSurfaceDark = Color(0xB80E203E);
  static const Color authSurfaceLight = Color(0xD6FFFFFF);
  static const Color authInputDark = Color(0x80030D1D);
  static const Color authInputLight = Color(0xFFFFFFFF);
  static const Color onBrandAccent = Color(0xFF06152B);
  // ─── Compatibility ──────────────────────

  static const Color textMuted = textMutedLight;
  static const Color divider = borderDark;
  static const Color border = borderDark;
  static const Color disabled = Color(0xFF8196B2);
}
