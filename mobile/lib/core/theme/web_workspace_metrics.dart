/// Final executive-shell CSS breakpoints, not the superseded 76px rail.
class WebWorkspaceMetrics {
  WebWorkspaceMetrics._();
  static const double compactBreakpoint = 760;
  static const double mediumBreakpoint = 1120;
  static const double maxFrameWidth = 1660;
  static const double frameRadius = 16;
  static const double desktopHeader = 70;
  static const double compactHeader = 64;
  static const double compactRail = 58;
  static const double railItemHeight = 43;
  static bool compact(double width) => width <= compactBreakpoint;
  static double railWidth(double width) => compact(width)
      ? 0
      : width <= mediumBreakpoint
      ? 206
      : 228;
  static double framePadding(double width) =>
      (width * .008).clamp(6.0, 12.0).toDouble();
}
