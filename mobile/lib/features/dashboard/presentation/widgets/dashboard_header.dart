import 'package:syntrace/shared/widgets/web_icon.dart';
import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';
import 'package:syntrace/core/permissions/permission_route_policy.dart';
import 'package:syntrace/core/router/routes.dart';
import 'package:syntrace/core/theme/app_theme_extension.dart';

/// Uses the team's approved Jarvis portrait from the React workspace.
class DashboardHeader extends StatelessWidget {
  final String name;
  final String? companyName;
  final bool Function(String)? allows;
  const DashboardHeader({
    super.key,
    required this.name,
    this.companyName,
    this.allows,
  });

  @override
  Widget build(BuildContext context) {
    final displayName = name.trim();
    final company = companyName?.trim();
    final greeting = displayName.isEmpty || displayName.toLowerCase() == 'user'
        ? 'Welcome back'
        : 'Welcome back, $displayName';
    final canJarvis =
        allows == null ||
        PermissionRoutePolicy.canOpen(AppRoutes.chat, allows!);
    if (!canJarvis) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(greeting, style: context.appText.headlineMedium),
          if (company != null && company.isNotEmpty)
            Text(company, style: context.appText.bodySmall),
        ],
      );
    }
    final actions =
        [
          (AppRoutes.chat, 'Ask Jarvis', Icons.auto_awesome_outlined),
          (AppRoutes.projects, 'Projects', Icons.folder_outlined),
          (AppRoutes.meetingAi, 'Meeting AI', Icons.calendar_month_outlined),
          if (allows != null &&
              !PermissionRoutePolicy.canOpen(AppRoutes.meetingAi, allows!))
            (AppRoutes.meetings, 'Meeting notes', Icons.event_note_outlined),
          (AppRoutes.graph, 'Knowledge Graph', Icons.hub_outlined),
        ].where(
          (item) =>
              allows != null && PermissionRoutePolicy.canOpen(item.$1, allows!),
        );
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final compact = width < 540;
        final dense = MediaQuery.textScalerOf(context).scale(14) > 19;
        final showSide = !compact && !dense;
        final portraitWidth = showSide
            ? (width * .25).clamp(120.0, 198.0)
            : (width * .31).clamp(64.0, 112.0);
        final greetingBlock = Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: const Color(0xFF143656),
                borderRadius: BorderRadius.circular(24),
                border: Border.all(color: const Color(0xFF36688E)),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  WebIcon(
                    Icons.graphic_eq_rounded,
                    color: Color(0xFF69D7FF),
                    size: 17,
                  ),
                  SizedBox(width: 6),
                  Flexible(
                    child: Text(
                      compact
                          ? 'JARVIS · AI ASSISTANT'
                          : 'JARVIS · YOUR AI WORKSPACE ASSISTANT',
                      style: TextStyle(
                        color: Color(0xFFCEF1FF),
                        fontSize: 10,
                        fontWeight: FontWeight.w800,
                        letterSpacing: .5,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 10),
            Text(
              greeting,
              style: context.appText.headlineMedium?.copyWith(
                color: const Color(0xFFF1FAFF),
                fontSize: compact ? 23 : 26,
                fontWeight: FontWeight.w800,
                height: 1.14,
                letterSpacing: -.6,
              ),
            ),
          ],
        );
        final details = Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const SizedBox(height: 8),
            const Text(
              'Monitor delivery, capture knowledge, and run team operations with Jarvis.',
              style: TextStyle(
                color: Color(0xFFBDD1E7),
                fontSize: 13,
                height: 1.45,
              ),
            ),
            if (actions.isNotEmpty) ...[
              const SizedBox(height: 12),
              Wrap(
                spacing: 7,
                runSpacing: 7,
                children: [
                  for (final (route, title, icon) in actions)
                    OutlinedButton.icon(
                      onPressed: () => context.go(route),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: const Color(0xFFE7F8FF),
                        backgroundColor: const Color(0xFF123551),
                        side: const BorderSide(color: Color(0xFF426F91)),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 8,
                        ),
                        minimumSize: const Size(0, 40),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(30),
                        ),
                      ),
                      icon: WebIcon(
                        icon,
                        size: 16,
                        color: const Color(0xFF65D6FF),
                      ),
                      label: Text(
                        title,
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                ],
              ),
            ],
          ],
        );
        final portrait = SizedBox(
          width: portraitWidth,
          child: AspectRatio(
            aspectRatio: 406 / 410,
            child: Image.asset(
              'assets/icons/jarvis-approved.webp',
              fit: BoxFit.contain,
              excludeFromSemantics: true,
            ),
          ),
        );
        return Container(
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: const Color(0xFF356B8A)),
            gradient: const LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [Color(0xFF092E51), Color(0xFF0C1836), Color(0xFF103F57)],
            ),
          ),
          child: Stack(
            children: [
              const Positioned.fill(
                child: IgnorePointer(
                  child: CustomPaint(painter: _JarvisWaves()),
                ),
              ),
              Padding(
                padding: EdgeInsets.all(compact ? 14 : 22),
                child: showSide
                    ? Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [greetingBlock, details],
                            ),
                          ),
                          const SizedBox(width: 8),
                          portrait,
                        ],
                      )
                    : Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (dense) ...[
                            Align(
                              alignment: Alignment.centerRight,
                              child: portrait,
                            ),
                            greetingBlock,
                          ] else
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.center,
                              children: [
                                Expanded(child: greetingBlock),
                                const SizedBox(width: 5),
                                portrait,
                              ],
                            ),
                          details,
                        ],
                      ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _JarvisWaves extends CustomPainter {
  const _JarvisWaves();
  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width * .83, size.height * .52);
    final glow = Paint()
      ..shader = RadialGradient(
        colors: [
          const Color(0xFF26C9FA).withValues(alpha: .19),
          const Color(0xFF26C9FA).withValues(alpha: 0),
        ],
      ).createShader(Rect.fromCircle(center: center, radius: size.width * .35));
    canvas.drawRect(Offset.zero & size, glow);
    for (var i = 0; i < 4; i++) {
      final shift = i * size.height * .035;
      final path = Path()
        ..moveTo(0, size.height * (.94 - i * .03))
        ..cubicTo(
          size.width * .35,
          size.height * .3 + shift,
          size.width * .57,
          size.height * 1.14,
          size.width,
          size.height * .31 + shift,
        );
      canvas.drawPath(
        path,
        Paint()
          ..color = const Color(0xFF55CFFF).withValues(alpha: .14 - i * .025)
          ..strokeWidth = 1.3
          ..style = PaintingStyle.stroke,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _JarvisWaves oldDelegate) => false;
}
