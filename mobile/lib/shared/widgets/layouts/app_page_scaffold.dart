import '../design_system/directory_panel.dart';
import '../design_system/workspace_motion.dart';
import 'package:syntrace/shared/widgets/web_icon.dart';
import 'package:material_ui/material_ui.dart';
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
            final isMobile = constraints.maxWidth < 580;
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

            final horizontalPadding = isMobile ? 14.0 : 16.0;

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
                            item is DirectoryPanel &&
                                    !isMobile ? 0 : 12,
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
                      shortViewport: constraints.maxHeight < 500,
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
  final bool shortViewport;
  final double horizontalPadding;
  final VoidCallback? onBack;

  const _PageHeader({
    required this.title,
    required this.subtitle,
    required this.actions,
    required this.showBackButton,
    required this.isMobile,
    required this.stackHeader,
    this.shortViewport = false,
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
    final compact = shortViewport || MediaQuery.sizeOf(context).height < 580 ||
        MediaQuery.textScalerOf(context).scale(14) > 19;
    final eyebrow = compact ? null : switch (title) {
      'Projects' => 'PROJECT PORTFOLIO',
      'Clients' => 'CUSTOMER DIRECTORY',
      'Team' => 'PEOPLE & ACCESS',
      'Notification center' => 'IN-APP',
      'Activity' => 'WORKSPACE FEED',
      'Jira Write' => 'AI TOOLS',
      'Traceability' => 'REQUIREMENTS & EVIDENCE',
      'Live meetings' => 'MEETING ROOMS',
      'Knowledge sources' => 'SOURCE LIBRARY',
      'Knowledge Graph' => 'ENGINEERING RELATIONSHIPS',
      'Tasks & bugs' => 'ISSUE TRACKER',
      'Meeting notes' => 'MEETING LIBRARY',
      'Roles & permissions' => 'ACCESS MANAGEMENT',
      'Audit logs' => 'WORKSPACE HISTORY',
      'My profile' || 'Employee Profile' => 'ACCOUNT DETAILS',
      'Integrations' => 'CONNECTED SERVICES',
      'Settings' => 'PREFERENCES',
      'Create project' => 'PROJECT PORTFOLIO',
      _ => null,
    };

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
                  fontSize: isMobile ? 24 : 27,
                  letterSpacing: -.65,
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
      children: [
        for (final action in actions) WorkspaceHover(lift: true, child: action),
      ],
    );

    final titleBlock = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (eyebrow != null) ...[
          if (!isMobile) ...[
            Text('Workspace  /  $title',
              style: TextStyle(fontSize: 12, color: context.appColors.textSecondary)),
            const SizedBox(height: 10),
          ],
          Text(eyebrow, style: TextStyle(fontSize: 10, letterSpacing: 1.25,
            fontWeight: FontWeight.w800, color: context.appColors.textSecondary)),
          const SizedBox(height: 5),
        ],
        WorkspaceArrival(child: heading),

        if (description != null && description.isNotEmpty)
          Padding(
            padding: EdgeInsets.only(left: 0, top: AppSpacing.xs),
            child: Text(
              description,
              style: context.appText.bodyMedium?.copyWith(
                color: context.appColors.textSecondary,
                fontSize: isMobile ? 12 : 13,
                height: 1.48,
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

/// Shared treatment for secondary routes. Keep route-specific navigation,
/// permission checks and footer actions in the calling screen.
class WorkspaceDetailScaffold extends StatelessWidget {
  const WorkspaceDetailScaffold({
    super.key,
    required this.appBar,
    required this.body,
    this.maxWidth = 1080,
    this.bottomNavigationBar,
    this.resizeToAvoidBottomInset,
    this.backgroundColor,
  });

  final PreferredSizeWidget? appBar;
  final Widget body;
  final Widget? bottomNavigationBar;
  final double maxWidth;
  final bool? resizeToAvoidBottomInset;
  final Color? backgroundColor;

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final theme = Theme.of(context);
    final narrow = MediaQuery.sizeOf(context).width < 600;
    final large = MediaQuery.textScalerOf(context).scale(14) > 19;
    final bar = theme.appBarTheme.copyWith(
      backgroundColor: colors.surface,
      foregroundColor: colors.textPrimary,
      surfaceTintColor: Colors.transparent,
      centerTitle: false,
      titleSpacing: 4,
      toolbarHeight: large ? 64 : (narrow ? 54 : 62),
      elevation: 0,
      scrolledUnderElevation: 0,
      shape: Border(bottom: BorderSide(color: colors.border)),
      titleTextStyle: theme.textTheme.titleLarge?.copyWith(
        color: colors.textPrimary,
        fontSize: narrow ? 17 : 20,
        fontWeight: FontWeight.w700,
        letterSpacing: -.4,
      ),
    );
    Widget constrain(Widget child) => Align(
      alignment: Alignment.topCenter,
      heightFactor: 1,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxWidth),
        child: SizedBox(width: double.infinity, child: child),
      ),
    );
    return Theme(
      data: theme.copyWith(
        appBarTheme: bar,
        cardTheme: theme.cardTheme.copyWith(
          color: colors.surface,
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
            side: BorderSide(color: colors.border),
          ),
        ),
      ),
      child: Scaffold(
        backgroundColor: backgroundColor ?? colors.canvas,
        resizeToAvoidBottomInset: resizeToAvoidBottomInset,
        appBar: appBar,
        bottomNavigationBar: bottomNavigationBar == null
            ? null : constrain(bottomNavigationBar!),
        body: SafeArea(
          top: appBar == null,
          bottom: bottomNavigationBar == null,
          child: constrain(body),
        ),
      ),
    );
  }
}

/// A small shared heading, with enough room for a long name at large text sizes.
class WorkspaceBanner extends StatelessWidget {
  const WorkspaceBanner({
    super.key,
    required this.title,
    required this.description,
    required this.mark,
    this.caption,
  });

  final String title, description;
  final String? caption;
  final Widget mark;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return LayoutBuilder(
      builder: (context, box) {
        final small = box.maxWidth < 460;
        final stacked = box.maxWidth < 300 ||
            MediaQuery.textScalerOf(context).scale(14) > 19;
        final badge = Container(
          width: 44,
          height: 44,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: const Color(0xff113958),
            border: Border.all(color: const Color(0xff275879)),
            borderRadius: BorderRadius.circular(13),
          ),
          child: IconTheme(
            data: const IconThemeData(size: 22, color: Color(0xff78ede2)),
            child: DefaultTextStyle(
              style: const TextStyle(
                fontWeight: FontWeight.w700, fontSize: 16,
                color: Color(0xff8df2e6),
              ),
              child: FittedBox(fit: BoxFit.scaleDown, child: mark),
            ),
          ),
        );
        final copy = Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (caption != null) ...[
              Text(caption!, style: theme.textTheme.labelSmall?.copyWith(
                color: const Color(0xff79e8dd),
                fontSize: 10, letterSpacing: 1.1, fontWeight: FontWeight.w700,
              )),
              const SizedBox(height: 5),
            ],
            Semantics(
              header: true,
              child: Text(title, style: theme.textTheme.titleLarge?.copyWith(
                color: Colors.white, fontWeight: FontWeight.w700,
                fontSize: small ? 18 : 22, letterSpacing: -.4, height: 1.23,
              )),
            ),
            const SizedBox(height: 5),
            Text(description, style: theme.textTheme.bodyMedium?.copyWith(
              color: const Color(0xffc1d5e9), height: 1.45,
              fontSize: small ? 12.5 : 14,
            )),
          ],
        );
        return WorkspaceArrival(
          child: Container(
            width: double.infinity,
            padding: EdgeInsets.all(small ? 14 : 20),
            decoration: BoxDecoration(
              gradient: const LinearGradient(
                colors: [Color(0xff091d38), Color(0xff0c3550)],
              ),
              borderRadius: BorderRadius.circular(15),
            ),
            child: stacked
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [badge, const SizedBox(height: 10), copy],
                  )
                : Row(
                    children: [
                      badge, const SizedBox(width: 13), Expanded(child: copy),
                    ],
                  ),
          ),
        );
      },
    );
  }
}
