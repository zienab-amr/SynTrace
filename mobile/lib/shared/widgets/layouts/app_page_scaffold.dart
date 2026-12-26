import 'package:syntrace/shared/widgets/web_icon.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import 'page_navigation_policy.dart';
import 'package:syntrace/core/theme/app_icons.dart';
import 'package:syntrace/core/theme/app_spacing.dart';
import 'package:syntrace/core/theme/app_text_styles.dart';
import 'package:syntrace/core/theme/app_theme_extension.dart';

class AppPageScaffold extends StatelessWidget {
  final String title;
  final String? subtitle;
  final List<Widget>? actions;
  final Widget? searchBar;
  final Widget? filterBar;
  final Widget? summary;
  final Widget child;

  /// Lazy body slivers share a single viewport with the page heading.
  final List<Widget>? bodySlivers;
  final RefreshCallback? onRefresh;
  final bool scrollable;
  final bool showBackButton;
  final double maxContentWidth;
  final EdgeInsets? contentPadding;
  final VoidCallback? onBack;

  const AppPageScaffold({
    super.key,
    required this.title,
    this.subtitle,
    this.actions,
    this.searchBar,
    this.filterBar,
    this.summary,
    this.child = const SizedBox.shrink(),
    this.bodySlivers,
    this.onRefresh,
    this.scrollable = false,
    this.showBackButton = false,
    this.maxContentWidth = 1400,
    this.contentPadding,
    this.onBack,
  });

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: context.appColors.canvas,
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final isMobile = constraints.maxWidth <= 760;
            final stackHeader =
                constraints.maxWidth < 580 ||
                MediaQuery.textScalerOf(context).scale(14) > 19;
            String? path;
            if (GoRouter.maybeOf(context) != null) {
              try {
                path = GoRouterState.of(context).matchedLocation;
              } catch (_) {
                path = GoRouter.maybeOf(
                  context,
                )?.routeInformationProvider.value.uri.path;
              }
            }
            final secondary = PageNavigationPolicy.isSecondary(path);
            final pageBack =
                !PageNavigationPolicy.isWorkspaceSection(path) &&
                (showBackButton || secondary);

            final horizontalPadding = isMobile ? 12.0 : 16.0;

            final padding =
                contentPadding ??
                EdgeInsets.fromLTRB(
                  horizontalPadding,
                  0,
                  horizontalPadding,
                  isMobile ? 10.0 : AppSpacing.xxl,
                );

            if (scrollable || bodySlivers != null) {
              final view = CustomScrollView(
                physics: const AlwaysScrollableScrollPhysics(),
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                slivers: [
                  SliverToBoxAdapter(
                    child: _PageHeader(
                      title: title,
                      subtitle: subtitle,
                      actions: actions ?? const [],
                      showBackButton: pageBack,
                      onBack: onBack,
                      isMobile: isMobile,
                      stackHeader: stackHeader,
                      horizontalPadding: horizontalPadding,
                    ),
                  ),
                  for (final item in [summary, searchBar, filterBar])
                    if (item != null)
                      SliverToBoxAdapter(
                        child: Padding(
                          padding: EdgeInsets.fromLTRB(
                            horizontalPadding,
                            0,
                            horizontalPadding,
                            8,
                          ),
                          child: item,
                        ),
                      ),
                  if (bodySlivers != null)
                    for (final sliver in bodySlivers!)
                      SliverPadding(
                        padding: EdgeInsets.only(
                          left: padding.left,
                          right: padding.right,
                        ),
                        sliver: sliver,
                      )
                  else
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: EdgeInsets.only(
                          left: padding.left,
                          right: padding.right,
                          top: padding.top,
                        ),
                        child: child,
                      ),
                    ),
                  SliverToBoxAdapter(child: SizedBox(height: padding.bottom)),
                ],
              );
              return Center(
                child: ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: maxContentWidth),
                  child: onRefresh == null
                      ? view
                      : RefreshIndicator(onRefresh: onRefresh!, child: view),
                ),
              );
            }
            return Center(
              child: ConstrainedBox(
                constraints: BoxConstraints(maxWidth: maxContentWidth),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _PageHeader(
                      title: title,
                      subtitle: constraints.maxHeight < 380 ? null : subtitle,
                      actions: actions ?? const [],
                      showBackButton: pageBack,
                      onBack: onBack,
                      isMobile: isMobile,
                      stackHeader: stackHeader,
                      horizontalPadding: horizontalPadding,
                    ),

                    if (summary != null && constraints.maxHeight >= 460)
                      Padding(
                        padding: EdgeInsets.fromLTRB(
                          horizontalPadding,
                          0,
                          horizontalPadding,
                          12,
                        ),
                        child: summary!,
                      ),
                    if (searchBar != null)
                      Padding(
                        padding: EdgeInsets.fromLTRB(
                          horizontalPadding,
                          0,
                          horizontalPadding,
                          isMobile ? 6 : AppSpacing.md,
                        ),
                        child: searchBar!,
                      ),

                    if (filterBar != null)
                      Padding(
                        padding: EdgeInsets.fromLTRB(
                          horizontalPadding,
                          0,
                          horizontalPadding,
                          isMobile ? 6 : AppSpacing.lg,
                        ),
                        child: filterBar!,
                      ),

                    Expanded(
                      child: Padding(padding: padding, child: child),
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

class _PageHeader extends StatelessWidget {
  final String title;
  final String? subtitle;
  final List<Widget> actions;
  final bool showBackButton;
  final bool isMobile;
  final bool stackHeader;
  final double horizontalPadding;
  final VoidCallback? onBack;

  const _PageHeader({
    required this.title,
    required this.subtitle,
    required this.actions,
    required this.showBackButton,
    required this.isMobile,
    required this.stackHeader,
    required this.horizontalPadding,
    this.onBack,
  });

  bool get _hasInlineActions =>
      actions.isNotEmpty &&
      actions.length <= 2 &&
      actions.every((action) => action is IconButton);

  void _handleBack(BuildContext context) {
    if (onBack != null) {
      onBack!();
      return;
    }

    if (context.canPop()) {
      context.pop();
    } else {
      final router = GoRouter.maybeOf(context);
      if (router != null) {
        router.go(
          PageNavigationPolicy.fallback(
            router.routeInformationProvider.value.uri.path,
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final description = subtitle?.trim();

    final heading = Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        if (showBackButton)
          IconButton(
            tooltip: 'Go back',
            onPressed: () => _handleBack(context),
            icon: const WebIcon(AppIcons.back, size: 20),
          ),

        Expanded(
          child: Text(
            title,
            style: (isMobile ? AppTextStyles.mobilePageTitle : AppTextStyles.h1)
                .copyWith(
                  color: context.appColors.textPrimary,
                  fontSize: isMobile ? 23 : 28,
                  fontWeight: FontWeight.w700,
                ),
          ),
        ),

        if (stackHeader && _hasInlineActions) ...[
          const SizedBox(width: AppSpacing.xs),
          ...actions,
        ],
      ],
    );

    final actionGroup = Wrap(
      spacing: AppSpacing.sm,
      runSpacing: AppSpacing.sm,
      children: actions,
    );

    final titleBlock = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        heading,

        if (description != null && description.isNotEmpty)
          Padding(
            padding: EdgeInsets.only(left: 0, top: AppSpacing.xs),
            child: Text(
              description,
              style: context.appText.bodyMedium?.copyWith(
                color: context.appColors.textSecondary,
                fontSize: isMobile ? 12 : null,
              ),
            ),
          ),
      ],
    );

    return Padding(
      padding: EdgeInsets.fromLTRB(
        horizontalPadding,
        isMobile ? 10 : 16,
        horizontalPadding,
        isMobile ? 8 : 14,
      ),
      child: stackHeader
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                titleBlock,

                if (actions.isNotEmpty && !_hasInlineActions) ...[
                  const SizedBox(height: AppSpacing.sm),
                  actionGroup,
                ],
              ],
            )
          : Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Expanded(child: titleBlock),

                if (actions.isNotEmpty) ...[
                  const SizedBox(width: AppSpacing.lg),
                  Flexible(
                    child: Align(
                      alignment: Alignment.centerRight,
                      child: actionGroup,
                    ),
                  ),
                ],
              ],
            ),
    );
  }
}
