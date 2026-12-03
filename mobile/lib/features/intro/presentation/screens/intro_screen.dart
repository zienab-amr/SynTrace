import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:syntrace/core/router/routes.dart';
import 'package:syntrace/core/theme/app_colors.dart';
import 'package:syntrace/core/theme/app_theme_extension.dart';
import 'package:syntrace/shared/widgets/logo_mark.dart';

class IntroScreen extends StatefulWidget {
  const IntroScreen({super.key});
  @override
  State<IntroScreen> createState() => _IntroScreenState();
}

class _IntroScreenState extends State<IntroScreen> {
  final _pages = PageController();
  int _index = 0;
  static const _stories = [
    (
      'PROJECT INTELLIGENCE, RECONNECTED',
      'Your work.\nConnected. Understood.',
      'Connect the pieces. See the bigger picture. Trace every decision.',
      Icons.hub_outlined,
    ),
    (
      'KNOWLEDGE SOURCES',
      'Every decision,\nremembered.',
      'Keep original meeting notes, documents and requirements connected to your work.',
      Icons.description_outlined,
    ),
    (
      'KNOWLEDGE GRAPH',
      'Every link,\nexplained.',
      'Explore connections across your workspace.',
      Icons.account_tree_outlined,
    ),
  ];
  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  void _enter() => context.push(AppRoutes.login);
  void _next() {
    if (_index == _stories.length - 1) {
      _enter();
      return;
    }
    if (MediaQuery.disableAnimationsOf(context)) {
      _pages.jumpToPage(_index + 1);
    } else {
      _pages.nextPage(
        duration: const Duration(milliseconds: 300),
        curve: const Cubic(.22, 1, .36, 1),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    return Scaffold(
      backgroundColor: colors.canvas,
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 980),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(18, 8, 18, 12),
              child: Column(
                children: [
                  Row(
                    children: [
                      const LogoMark(size: 30),
                      const SizedBox(width: 8),
                      Text('SynTrace', style: context.appText.titleMedium),
                      const Spacer(),
                      TextButton(onPressed: _enter, child: const Text('Skip')),
                    ],
                  ),
                  Expanded(
                    child: PageView.builder(
                      controller: _pages,
                      itemCount: _stories.length,
                      onPageChanged: (index) => setState(() => _index = index),
                      itemBuilder: (context, index) {
                        final story = _stories[index];
                        return LayoutBuilder(
                          builder: (context, constraints) {
                            final wide = constraints.maxWidth >= 680;
                            final art = _IntroArt(icon: story.$4);
                            final copy = Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: wide
                                  ? CrossAxisAlignment.start
                                  : CrossAxisAlignment.center,
                              children: [
                                Text(
                                  story.$1,
                                  textAlign: wide
                                      ? TextAlign.start
                                      : TextAlign.center,
                                  style: context.appText.labelSmall?.copyWith(
                                    color: Theme.of(
                                      context,
                                    ).colorScheme.primary,
                                    letterSpacing: 1,
                                  ),
                                ),
                                const SizedBox(height: 10),
                                Text(
                                  story.$2,
                                  textAlign: wide
                                      ? TextAlign.start
                                      : TextAlign.center,
                                  style: context.appText.headlineLarge
                                      ?.copyWith(
                                        fontSize: wide ? 38 : 28,
                                        height: 1.15,
                                      ),
                                ),
                                const SizedBox(height: 10),
                                Text(
                                  story.$3,
                                  textAlign: wide
                                      ? TextAlign.start
                                      : TextAlign.center,
                                  style: context.appText.bodyMedium?.copyWith(
                                    color: colors.textSecondary,
                                  ),
                                ),
                              ],
                            );
                            return SingleChildScrollView(
                              child: ConstrainedBox(
                                constraints: BoxConstraints(
                                  minHeight: constraints.maxHeight,
                                ),
                                child: Center(
                                  child: wide
                                      ? Row(
                                          children: [
                                            Expanded(child: copy),
                                            const SizedBox(width: 24),
                                            Expanded(child: art),
                                          ],
                                        )
                                      : Column(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            art,
                                            const SizedBox(height: 20),
                                            copy,
                                          ],
                                        ),
                                ),
                              ),
                            );
                          },
                        );
                      },
                    ),
                  ),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      for (var i = 0; i < _stories.length; i++)
                        Padding(
                          padding: const EdgeInsets.all(3),
                          child: Container(
                            width: i == _index ? 20 : 7,
                            height: 7,
                            decoration: BoxDecoration(
                              color: i == _index
                                  ? Theme.of(context).colorScheme.primary
                                  : colors.borderStrong,
                              borderRadius: BorderRadius.circular(8),
                            ),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 420),
                    child: SizedBox(
                      width: double.infinity,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: const LinearGradient(
                            colors: [AppColors.brandBlue, AppColors.brandMint],
                          ),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: FilledButton(
                          onPressed: _next,
                          style: FilledButton.styleFrom(
                            backgroundColor: Colors.transparent,
                            foregroundColor: AppColors.onBrandAccent,
                            minimumSize: const Size(0, 48),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                          ),
                          child: Text(
                            _index == _stories.length - 1
                                ? 'Enter SynTrace →'
                                : 'Continue →',
                          ),
                        ),
                      ),
                    ),
                  ),
                  TextButton(onPressed: _enter, child: const Text('Sign in')),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Static illustration avoids continuous canvas repaint on mobile.
class _IntroArt extends StatelessWidget {
  const _IntroArt({required this.icon});
  final IconData icon;
  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 290),
      child: AspectRatio(
        aspectRatio: 1.65,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: colors.surface,
            border: Border.all(color: colors.borderStrong),
            borderRadius: BorderRadius.circular(20),
          ),
          child: Stack(
            alignment: Alignment.center,
            children: [
              Positioned.fill(
                child: CustomPaint(
                  painter: _ConnectionLines(color: colors.borderStrong),
                ),
              ),
              DecoratedBox(
                decoration: BoxDecoration(
                  color: colors.surfaceElevated,
                  shape: BoxShape.circle,
                  border: Border.all(color: AppColors.brandBlue),
                ),
                child: const Padding(
                  padding: EdgeInsets.all(14),
                  child: LogoMark(size: 48),
                ),
              ),
              Positioned(left: 12, top: 12, child: _Node(icon: icon)),
              const Positioned(
                right: 12,
                bottom: 12,
                child: _Node(icon: Icons.code),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Node extends StatelessWidget {
  const _Node({required this.icon});
  final IconData icon;
  @override
  Widget build(BuildContext context) => Container(
    width: 38,
    height: 38,
    decoration: BoxDecoration(
      color: context.appColors.surfaceElevated,
      border: Border.all(color: context.appColors.borderStrong),
      borderRadius: BorderRadius.circular(9),
    ),
    child: Icon(icon, color: Theme.of(context).colorScheme.primary, size: 18),
  );
}

class _ConnectionLines extends CustomPainter {
  const _ConnectionLines({required this.color});
  final Color color;
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 1.5;
    final center = size.center(Offset.zero);
    canvas.drawLine(const Offset(31, 31), center, paint);
    canvas.drawLine(center, Offset(size.width - 31, size.height - 31), paint);
  }

  @override
  bool shouldRepaint(covariant _ConnectionLines oldDelegate) =>
      color != oldDelegate.color;
}
