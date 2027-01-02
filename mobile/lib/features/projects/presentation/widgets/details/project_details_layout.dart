import 'package:syntrace/shared/widgets/design_system/workspace_motion.dart';
import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';
import 'package:syntrace/core/router/routes.dart';
import 'package:syntrace/core/theme/app_theme_extension.dart';

class ProjectDetailsLayout extends StatefulWidget {
  const ProjectDetailsLayout({
    super.key,
    required this.title,
    required this.actions,
    required this.child,
  });

  final String title;
  final List<Widget> actions;
  final Widget child;

  @override
  State<ProjectDetailsLayout> createState() => _ProjectDetailsLayoutState();
}

class _ProjectDetailsLayoutState extends State<ProjectDetailsLayout> {
  bool _collapsed = false;
  double _distance = 0;

  void _setCollapsed(bool value) {
    if (!mounted || _collapsed == value) return;
    setState(() => _collapsed = value);
  }

  bool _handleScroll(ScrollNotification notification) {
    if (notification.metrics.axis != Axis.vertical) {
      return false;
    }

    if (notification.metrics.pixels <=
        notification.metrics.minScrollExtent + 2) {
      _distance = 0;
      _setCollapsed(false);
      return false;
    }

    if (notification is ScrollUpdateNotification &&
        notification.dragDetails != null) {
      final delta = notification.scrollDelta ?? 0;

      if (delta.sign != _distance.sign) {
        _distance = 0;
      }

      _distance += delta;

      if (_distance >= 32 && !_collapsed) {
        _setCollapsed(true);
        _distance = 0;
      } else if (_distance <= -24 && _collapsed) {
        _setCollapsed(false);
        _distance = 0;
      }
    }

    return false;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: context.appColors.canvas,
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final mobile = constraints.maxWidth <= 760;
            final compact = mobile && _collapsed;

            return Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 1400),
                child: Padding(
                  padding: EdgeInsets.symmetric(horizontal: mobile ? 12 : 24),
                  child: Column(
                    children: [
                      _ProjectHeader(
                        title: widget.title,
                        actions: widget.actions,
                        mobile: mobile,
                        compact: compact,
                        onToggle: () => _setCollapsed(!_collapsed),
                      ),
                      Expanded(
                        child: NotificationListener<ScrollNotification>(
                          onNotification: _handleScroll,
                          child: widget.child,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

class _ProjectHeader extends StatelessWidget {
  const _ProjectHeader({
    required this.title,
    required this.actions,
    required this.mobile,
    required this.compact,
    required this.onToggle,
  });

  final String title;
  final List<Widget> actions;
  final bool mobile;
  final bool compact;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    final heading = Row(
      children: [
        IconButton(
          tooltip: 'Back',
          onPressed: () async {
            final router = GoRouter.maybeOf(context);
            if (router != null) {
              if (router.canPop()) {
                router.pop();
              } else {
                router.go(AppRoutes.projects);
              }
            } else {
              await Navigator.maybePop(context);
            }
          },
          icon: const Icon(Icons.arrow_back_rounded),
        ),
        Expanded(
          child: Text(
            title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: (compact
                ? theme.textTheme.titleMedium
                : theme.textTheme.titleLarge)?.copyWith(
              letterSpacing: -.5,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
        if (mobile && actions.isNotEmpty)
          IconButton(
            tooltip: compact ? 'Show project actions' : 'Hide project actions',
            onPressed: onToggle,
            icon: Icon(
              compact ? Icons.expand_more_rounded : Icons.expand_less_rounded,
            ),
          ),
      ],
    );

    final toolbar = Wrap(
      alignment: WrapAlignment.start,
      spacing: 6,
      runSpacing: 4,
      children: [
        for (final action in actions) WorkspaceHover(lift: true, child: action),
      ],
    );

    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: mobile
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                heading,
                AnimatedSize(
                  duration: MediaQuery.disableAnimationsOf(context)
                      ? Duration.zero
                      : const Duration(milliseconds: 180),
                  curve: Curves.easeOutCubic,
                  alignment: Alignment.topCenter,
                  child: compact || actions.isEmpty
                      ? const SizedBox(width: double.infinity)
                      : Align(alignment: Alignment.centerLeft, child: toolbar),
                ),
              ],
            )
          : Row(
              children: [
                Expanded(child: heading),
                if (actions.isNotEmpty) Flexible(child: toolbar),
              ],
            ),
    );
  }
}
