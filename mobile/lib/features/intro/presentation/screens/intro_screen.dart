import 'dart:math' as math;
import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';
import 'package:syntrace/core/router/routes.dart';
import 'package:syntrace/shared/widgets/logo_mark.dart';
import '../widgets/intro_cinematic_scene.dart';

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
      '01 / CONNECT',
      'Your entire workspace.',
      'One clear picture.',
      'Bring Jira, GitHub and knowledge sources into a connected engineering workspace.',
      'Connect  •  Discover  •  Understand',
    ),
    (
      '02 / UNDERSTAND',
      'Never lose',
      'the reason why.',
      'Turn meeting context into reviewable requirements and actionable Jira drafts.',
      'Capture  •  Review  •  Approve',
    ),
    (
      '03 / TRACE',
      'Follow every decision',
      'all the way to delivery.',
      'Explore the links between requirements, code evidence, testing and delivery.',
      'Explore  •  Verify  •  Deliver',
    ),
  ];

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  void _enter() => context.push(AppRoutes.login);
  void _go(int index) {
    if (!_pages.hasClients) return;
    if (MediaQuery.disableAnimationsOf(context)) {
      _pages.jumpToPage(index);
    } else {
      _pages.animateToPage(
        index,
        duration: const Duration(milliseconds: 285),
        curve: Curves.easeOutCubic,
      );
    }
  }

  void _next() {
    if (_index == 2) {
      _enter();
    } else {
      _go(_index + 1);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final reduced = MediaQuery.disableAnimationsOf(context);
    return Scaffold(
      backgroundColor: scheme.surface,
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, viewport) {
            final wide = viewport.maxWidth >= 860 &&
                MediaQuery.textScalerOf(context).scale(14) <= 19;
            final short = viewport.maxHeight < 610;
            final padding = wide ? 32.0 : 16.0;
            return Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 1280),
                child: SingleChildScrollView(
                  child: SizedBox(
                    height: math.max(viewport.maxHeight, 560.0),
                    child: Padding(
                      padding: EdgeInsets.fromLTRB(padding, 8, padding, 10),
                      child: Column(
                        children: [
                          Row(
                            children: [
                              const LogoMark(size: 34),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  'SynTrace',
                                  style: theme.textTheme.titleLarge?.copyWith(
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                              ),
                              TextButton(
                                onPressed: _enter,
                                child: const Text('Skip'),
                              ),
                            ],
                          ),
                          SizedBox(height: short ? 6 : 16),
                          Expanded(
                            child: PageView.builder(
                              controller: _pages,
                              itemCount: 3,
                              onPageChanged: (i) => setState(() => _index = i),
                              itemBuilder: (context, index) => LayoutBuilder(
                                builder: (context, space) {
                                  final story = _stories[index];
                                  final art = IntroScene(
                                    index: index,
                                    active: index == _index,
                                  );
                                  final copy = TweenAnimationBuilder<double>(
                                    key: ValueKey((
                                      index,
                                      index == _index,
                                      reduced,
                                    )),
                                    tween: Tween(
                                      begin: reduced || index != _index
                                          ? 1.0
                                          : 0.0,
                                      end: 1.0,
                                    ),
                                    duration: reduced
                                        ? Duration.zero
                                        : const Duration(milliseconds: 320),
                                    curve: Curves.easeOutCubic,
                                    builder: (context, t, child) => Opacity(
                                      opacity: t,
                                      child: Transform.translate(
                                        offset: Offset(0, 14 * (1 - t)),
                                        child: child,
                                      ),
                                    ),
                                    child: _StoryCopy(story: story, wide: wide),
                                  );
                                  if (wide) {
                                    return SingleChildScrollView(
                                      child: ConstrainedBox(
                                        constraints: BoxConstraints(
                                          minHeight: space.maxHeight,
                                        ),
                                        child: Row(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.center,
                                          children: [
                                            Expanded(
                                              child: Padding(
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                      horizontal: 20,
                                                      vertical: 24,
                                                    ),
                                                child: copy,
                                              ),
                                            ),
                                            const SizedBox(width: 30),
                                            Expanded(
                                              flex: 1,
                                              child: SizedBox(
                                                height: math.min(
                                                  560.0,
                                                  math.max(
                                                    300.0,
                                                    space.maxHeight - 12,
                                                  ),
                                                ),
                                                child: art,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    );
                                  }
                                  final artHeight = math.min(
                                    420.0,
                                    math.max(158.0, space.maxHeight * (short ? .41 : .48)),
                                  );
                                  return SingleChildScrollView(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.stretch,
                                      children: [
                                        Center(
                                          child: ConstrainedBox(
                                            constraints: const BoxConstraints(
                                              maxWidth: 520,
                                            ),
                                            child: SizedBox(
                                              width: double.infinity,
                                              height: artHeight,
                                              child: art,
                                            ),
                                          ),
                                        ),
                                        SizedBox(height: short ? 12 : 20),
                                        copy,
                                        const SizedBox(height: 12),
                                      ],
                                    ),
                                  );
                                },
                              ),
                            ),
                          ),
                          const SizedBox(height: 8),
                          ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 480),
                            child: Column(
                              children: [
                                Row(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    for (var i = 0; i < 3; i++)
                                      Semantics(
                                        button: true,
                                        selected: i == _index,
                                        label: 'Page ${i + 1} of 3',
                                        child: InkWell(
                                          onTap: () => _go(i),
                                          borderRadius: BorderRadius.circular(
                                            16,
                                          ),
                                          child: Padding(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 10,
                                              vertical: 17,
                                            ),
                                            child: AnimatedContainer(
                                              duration: reduced
                                                  ? Duration.zero
                                                  : const Duration(
                                                      milliseconds: 165,
                                                    ),
                                              width: i == _index ? 30 : 9,
                                              height: 6,
                                              decoration: BoxDecoration(
                                                color: i == _index
                                                    ? scheme.primary
                                                    : scheme.outlineVariant,
                                                borderRadius:
                                                    BorderRadius.circular(8),
                                              ),
                                            ),
                                          ),
                                        ),
                                      ),
                                  ],
                                ),
                                SizedBox(
                                  width: double.infinity,
                                  child: FilledButton(
                                    onPressed: _next,
                                    style: FilledButton.styleFrom(
                                      minimumSize: const Size(0, 54),
                                      shape: RoundedRectangleBorder(
                                        borderRadius: BorderRadius.circular(18),
                                      ),
                                    ),
                                    child: Row(
                                      mainAxisAlignment:
                                          MainAxisAlignment.center,
                                      children: [
                                        Flexible(
                                          child: Text(
                                            _index == 2
                                                ? 'Get started'
                                                : 'Continue',
                                            textAlign: TextAlign.center,
                                          ),
                                        ),
                                        const SizedBox(width: 12),
                                        const Icon(
                                          Icons.arrow_forward_rounded,
                                          size: 19,
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                                TextButton(
                                  onPressed: _enter,
                                  child: const Text('Sign in'),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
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

class _StoryCopy extends StatelessWidget {
  const _StoryCopy({required this.story, required this.wide});
  final (String, String, String, String, String) story;
  final bool wide;
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          story.$1,
          style: theme.textTheme.labelMedium?.copyWith(
            letterSpacing: 2,
            color: scheme.primary,
            fontWeight: FontWeight.w800,
          ),
        ),
        const SizedBox(height: 12),
        Text.rich(
          TextSpan(
            text: '${story.$2}\n',
            children: [
              TextSpan(
                text: story.$3,
                style: TextStyle(color: scheme.primary),
              ),
            ],
          ),
          style: theme.textTheme.headlineLarge?.copyWith(
            fontSize: wide ? 45 : (MediaQuery.sizeOf(context).width < 390 ? 26 : 30),
            height: 1.10,
            fontWeight: FontWeight.w800,
            letterSpacing: -1.2,
            color: scheme.onSurface,
          ),
        ),
        const SizedBox(height: 14),
        Text(
          story.$4,
          style: theme.textTheme.bodyLarge?.copyWith(
            height: 1.5,
            color: scheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 16),
        Text(
          story.$5,
          style: theme.textTheme.labelMedium?.copyWith(
            color: scheme.onSurfaceVariant,
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    );
  }
}
