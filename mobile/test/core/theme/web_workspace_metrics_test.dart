import 'package:flutter_test/flutter_test.dart';
import 'package:syntrace/core/theme/web_workspace_metrics.dart';
import 'package:syntrace/core/theme/app_colors.dart';

void main() {
  test('compact breakpoint matches final web CSS', () {
    expect(WebWorkspaceMetrics.compact(760), isTrue);
    expect(WebWorkspaceMetrics.compact(761), isFalse);
  });
  test('desktop rail matches final executive shell', () {
    expect(WebWorkspaceMetrics.railWidth(760), 0);
    expect(WebWorkspaceMetrics.railWidth(761), 206);
    expect(WebWorkspaceMetrics.railWidth(1120), 206);
    expect(WebWorkspaceMetrics.railWidth(1121), 228);
  });
  test('outer frame uses CSS clamp', () {
    expect(WebWorkspaceMetrics.framePadding(390), 6);
    expect(WebWorkspaceMetrics.framePadding(1000), 8);
    expect(WebWorkspaceMetrics.framePadding(1920), 12);
  });
  test('brand matches the web reference', () {
    expect(AppColors.brandNavy.toARGB32(), 0xFF071329);
    expect(AppColors.brandBlue.toARGB32(), 0xFF31B9FF);
    expect(AppColors.brandMint.toARGB32(), 0xFF20DDA8);
    expect(AppColors.brandIce.toARGB32(), 0xFFF0F7FF);
  });
}
