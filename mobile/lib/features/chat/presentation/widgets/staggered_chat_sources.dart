import 'package:material_ui/material_ui.dart';
import '../../data/models/chat_source_model.dart';
import 'chat_source_card.dart';

class StaggeredChatSources extends StatefulWidget {
  const StaggeredChatSources({
    super.key,
    required this.sources,
    this.animate = false,
  });
  final List<ChatSourceModel> sources;
  final bool animate;
  @override
  State<StaggeredChatSources> createState() => _StaggeredChatSourcesState();
}

class _StaggeredChatSourcesState extends State<StaggeredChatSources> {
  bool _expanded = false;
  int _revision = 0;
  @override
  void didUpdateWidget(covariant StaggeredChatSources oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.sources.length != widget.sources.length ||
        !oldWidget.sources.asMap().entries.every(
          (e) => e.value == widget.sources[e.key],
        )) {
      _expanded = false;
      _revision++;
    }
  }

  @override
  Widget build(BuildContext context) {
    if (widget.sources.isEmpty) return const SizedBox.shrink();
    final count = widget.sources.length;
    final reduced = MediaQuery.disableAnimationsOf(context);
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Icon(
              Icons.link_rounded,
              size: 17,
              color: theme.colorScheme.primary,
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                'Sources ($count)',
                style: theme.textTheme.titleSmall,
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        TweenAnimationBuilder<double>(
          key: ValueKey(_revision),
          tween: Tween(begin: widget.animate && !reduced ? 0.0 : 1.0, end: 1.0),
          duration: reduced ? Duration.zero : const Duration(milliseconds: 300),
          builder: (context, t, child) => Opacity(opacity: t, child: child),
          child: AnimatedSize(
            duration: reduced
                ? Duration.zero
                : const Duration(milliseconds: 240),
            alignment: Alignment.topCenter,
            curve: Curves.easeOutCubic,
            child: Column(
              children: [
                for (final source
                    in _expanded ? widget.sources : widget.sources.take(2))
                  ChatSourceCard(source: source),
              ],
            ),
          ),
        ),
        if (count > 2)
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: TextButton.icon(
              onPressed: () => setState(() => _expanded = !_expanded),
              icon: Icon(
                _expanded
                    ? Icons.keyboard_arrow_up_rounded
                    : Icons.keyboard_arrow_down_rounded,
              ),
              label: Text(_expanded ? 'View less' : 'View more (${count - 2})'),
            ),
          ),
      ],
    );
  }
}
