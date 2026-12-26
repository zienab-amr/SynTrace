/// Full-viewport workspace metrics shared by native and web layouts.
class WebWorkspaceMetrics {
  WebWorkspaceMetrics._();
  static const double compactBreakpoint = 760;
  static const double mediumBreakpoint = 1120;
  static const double maxFrameWidth = double.infinity;
  static const double frameRadius = 16;
  static const double desktopHeader = 64;
  static const double compactHeader = 64;
  static const double compactRail = 58;
  static const double railItemHeight = 43;
  static bool compact(double width) => width <= compactBreakpoint;
  static double railWidth(double width) => compact(width)
      ? 0
      : width <= mediumBreakpoint
      ? 206
      : 240;
  static double framePadding(double width) => compact(width) ? 0 : 8;
}
