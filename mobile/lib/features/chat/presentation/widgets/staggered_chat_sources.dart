import 'package:flutter/material.dart';

import '../../data/models/chat_source_model.dart';
import 'chat_source_card.dart';

class StaggeredChatSources extends StatefulWidget {
  final List<ChatSourceModel> sources;
  final bool animate;
  const StaggeredChatSources({
    super.key,
    required this.sources,
    this.animate = false,
  });

  @override
  State<StaggeredChatSources> createState() => _StaggeredChatSourcesState();
}

class _StaggeredChatSourcesState extends State<StaggeredChatSources>
    with SingleTickerProviderStateMixin {
  late final AnimationController _reveal = AnimationController(vsync: this);
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_started) {
      _started = true;
      _start();
    } else if (MediaQuery.disableAnimationsOf(context)) {
      _reveal.stop();
      _reveal.value = 1;
    }
  }

  @override
  void didUpdateWidget(covariant StaggeredChatSources oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.sources.length != widget.sources.length ||
        !oldWidget.sources.asMap().entries.every(
          (e) => e.value == widget.sources[e.key],
        ) ||
        oldWidget.animate != widget.animate) {
      _start();
    }
  }

  void _start() {
    _reveal.stop();
    if (!widget.animate ||
        widget.sources.isEmpty ||
        MediaQuery.disableAnimationsOf(context)) {
      _reveal.value = 1;
      return;
    }
    final ms = (180 + 100 * (widget.sources.length - 1))
        .clamp(180, 1600)
        .toInt();
    _reveal.duration = Duration(milliseconds: ms);
    _reveal.forward(from: 0);
  }

  @override
  void dispose() {
    _reveal.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.sources.isEmpty) return const SizedBox.shrink();
    final count = widget.sources.length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Sources ($count)', style: Theme.of(context).textTheme.titleSmall),
        const SizedBox(height: 6),
        for (var i = 0; i < count; i++) _source(i, count),
      ],
    );
  }

  Widget _source(int i, int count) {
    // One controller for the list; no per-source timers or delayed callbacks.
    final begin = count == 1 ? 0.0 : .78 * i / (count - 1);
    final end = (begin + .22).clamp(0.0, 1.0).toDouble();
    final progress = _reveal.drive(
      CurveTween(curve: Interval(begin, end, curve: Curves.easeOut)),
    );
    return AnimatedBuilder(
      animation: progress,
      child: ChatSourceCard(source: widget.sources[i]),
      builder: (context, child) => ClipRect(
        child: Align(
          alignment: Alignment.topCenter,
          heightFactor: progress.value,
          child: Opacity(
            opacity: progress.value,
            child: ExcludeSemantics(
              excluding: progress.value < .98,
              child: IgnorePointer(
                ignoring: progress.value < .98,
                child: child,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
