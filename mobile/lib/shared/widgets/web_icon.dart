import 'package:material_ui/material_ui.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:syntrace/core/theme/app_icons.dart';

/// The workspace's own React SVG artwork, with native Icon fallback for
/// platform-specific actions not represented in the shared web icon set.
class WebIcon extends StatelessWidget {
  const WebIcon(
    this.icon, {
    super.key,
    this.size,
    this.color,
    this.semanticLabel,
  });
  final IconData? icon;
  final double? size;
  final Color? color;
  final String? semanticLabel;

  // One mapping shared across navigation, dashboard and actions.
  static final _mapping = <IconData, String>{
    AppIcons.dashboard: 'grid',
    AppIcons.projects: 'folder',
    AppIcons.repository: 'book',
    AppIcons.chat: 'chat',
    AppIcons.graph: 'graph',
    AppIcons.menu: 'panel',
    AppIcons.settings: 'settings',
    AppIcons.permissions: 'users',
    AppIcons.security: 'book',
    AppIcons.clients: 'users',
    AppIcons.employees: 'users',
    AppIcons.meetings: 'calendar',
    AppIcons.tasks: 'check',
    AppIcons.profile: 'users',
    AppIcons.integrations: 'plug',
    AppIcons.notifications: 'bell',
    AppIcons.ai: 'spark',
    AppIcons.search: 'search',
    AppIcons.filter: 'filter',
    AppIcons.add: 'plus',
    AppIcons.edit: 'edit',
    AppIcons.close: 'close',
    AppIcons.check: 'check',
    AppIcons.refresh: 'refresh',
    AppIcons.more: 'more',
    AppIcons.forward: 'arrow',
    AppIcons.chevronDown: 'chevron',
    AppIcons.clock: 'clock',
    AppIcons.info: 'info',
    AppIcons.warning: 'alert',
    AppIcons.logout: 'logout',
    Icons.link: 'link',
    Icons.event_note_outlined: 'calendar',
    Icons.folder_outlined: 'folder',
    Icons.folder_open_outlined: 'folder',
    Icons.calendar_month_outlined: 'calendar',
    Icons.hub_outlined: 'graph',
    Icons.auto_awesome_outlined: 'spark',
    Icons.auto_awesome: 'spark',
    Icons.task_alt_outlined: 'tasks',
    Icons.assignment_ind_outlined: 'tasks',
    Icons.arrow_forward_rounded: 'arrow',
    Icons.arrow_forward: 'arrow',
    Icons.refresh_rounded: 'refresh',
    Icons.search_rounded: 'search',
    Icons.add_rounded: 'plus',
    Icons.close_rounded: 'close',
    Icons.menu_book_outlined: 'book',
    Icons.refresh: 'refresh',
    Icons.search: 'search',
    Icons.add: 'plus',
    Icons.close: 'close',
    Icons.check: 'check',
    Icons.more_horiz: 'more',
    Icons.info_outline: 'info',
    Icons.people_outline: 'users',
    Icons.notifications_none: 'bell',
    Icons.settings_outlined: 'settings',
    Icons.description_outlined: 'book',
    Icons.warning_amber_rounded: 'alert',
  };

  static String? assetFor(IconData? icon) => _mapping[icon];

  @override
  Widget build(BuildContext context) {
    final theme = IconTheme.of(context);
    final name = assetFor(icon);
    if (name == null) {
      return Icon(icon, size: size, color: color, semanticLabel: semanticLabel);
    }
    final extent = size ?? theme.size ?? 24;
    final tint =
        color ?? theme.color ?? Theme.of(context).colorScheme.onSurface;
    final opacity = theme.opacity ?? 1;
    return Center(
      widthFactor: 1,
      heightFactor: 1,
      child: SvgPicture.asset(
        'assets/icons/workspace/$name.svg',
        width: extent,
        height: extent,
        colorFilter: ColorFilter.mode(
          tint.withValues(alpha: tint.a * opacity),
          BlendMode.srcIn,
        ),
        semanticsLabel: semanticLabel,
        excludeFromSemantics: semanticLabel == null,
      ),
    );
  }
}
