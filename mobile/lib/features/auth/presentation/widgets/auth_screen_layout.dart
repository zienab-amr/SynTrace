import 'package:syntrace/shared/widgets/design_system/workspace_motion.dart';
import 'package:material_ui/material_ui.dart';
import 'package:syntrace/core/theme/app_colors.dart';
import 'package:syntrace/core/theme/app_gradients.dart';
import 'package:syntrace/core/theme/app_theme_extension.dart';
import 'package:syntrace/features/auth/presentation/widgets/auth_branding_panel.dart';
import 'package:syntrace/features/auth/presentation/widgets/auth_header.dart';

class AuthScreenLayout extends StatelessWidget {
  final String title, subtitle;
  final List<Widget> formFields;
  final Widget submitButton, footer;
  final Widget? demoHint;

  const AuthScreenLayout({
    super.key,
    required this.title,
    required this.subtitle,
    required this.formFields,
    required this.submitButton,
    this.demoHint,
    required this.footer,
  });

  @override
  Widget build(BuildContext context) {
    final dark = context.isDarkMode;
    return Scaffold(
      backgroundColor: dark
          ? AppColors.authBackgroundDark
          : AppColors.authBackgroundLight,
      body: DecoratedBox(
        decoration: BoxDecoration(gradient: AppGradients.signature(context)),
        child: SafeArea(
          child: LayoutBuilder(
            builder: (context, constraints) {
              final wide =
                  constraints.maxWidth >= 900 &&
                  constraints.maxHeight >= 640 &&
                  MediaQuery.textScalerOf(context).scale(14) <= 19;
              final narrow = constraints.maxWidth < 390;
              return Row(
                children: [
                  if (wide)
                    Expanded(
                      flex: 54,
                      child: TickerMode(
                        enabled: !MediaQuery.disableAnimationsOf(context),
                        child: const RepaintBoundary(
                          child: AuthBrandingPanel(),
                        ),
                      ),
                    ),
                  Expanded(
                    flex: 46,
                    child: Center(
                      child: SingleChildScrollView(
                        keyboardDismissBehavior:
                            ScrollViewKeyboardDismissBehavior.onDrag,
                        padding: EdgeInsets.symmetric(
                          horizontal: wide ? 28 : (narrow ? 10 : 18),
                          vertical: narrow ? 12 : 24,
                        ),
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 460),
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              color: dark
                                  ? AppColors.authSurfaceDark
                                  : AppColors.authSurfaceLight,
                              border: Border.all(
                                color: context.appColors.borderStrong,
                              ),
                              borderRadius: BorderRadius.circular(16),
                            ),
                            child: Padding(
                              padding: EdgeInsets.fromLTRB(
                                wide ? 30 : (narrow ? 14 : 20),
                                28,
                                wide ? 30 : (narrow ? 14 : 20),
                                22,
                              ),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  WorkspaceArrival(
                                    child: AuthHeader(
                                      title: title,
                                      subtitle: subtitle,
                                    ),
                                  ),
                                  const SizedBox(height: 24),
                                  ...formFields,
                                  const SizedBox(height: 20),
                                  submitButton,
                                  if (demoHint != null) ...[
                                    const SizedBox(height: 16),
                                    demoHint!,
                                  ],
                                  const SizedBox(height: 20),
                                  footer,
                                  const SizedBox(height: 16),
                                  Text(
                                    'SynTrace · Engineering workspace',
                                    textAlign: TextAlign.center,
                                    style: context.appText.bodySmall?.copyWith(
                                      color: context.appColors.textSecondary,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}
