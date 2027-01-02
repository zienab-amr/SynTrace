import 'package:material_ui/material_ui.dart';

/// Animate only newly mounted content. Reuse the child across animation frames.
class WorkspaceArrival extends StatelessWidget {
  const WorkspaceArrival({super.key, required this.child, this.index = 0});
  final Widget child;
  final int index;

  @override
  Widget build(BuildContext context) {
    if (index >= 8 || MediaQuery.disableAnimationsOf(context)) return child;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0.0, end: 1.0),
      duration: Duration(milliseconds: 205 + 21 * index),
      curve: const Cubic(.22, .8, .26, 1),
      child: child,
      builder: (_, value, content) => Transform.translate(
        offset: Offset(0, 8 * (1 - value)),
        child: Opacity(opacity: .55 + .45 * value, child: content),
      ),
    );
  }
}

class WorkspaceHover extends StatefulWidget {
  const WorkspaceHover({super.key, required this.child, this.lift = false});
  final Widget child;
  final bool lift;

  @override
  State<WorkspaceHover> createState() => _WorkspaceHoverState();
}

class _WorkspaceHoverState extends State<WorkspaceHover> {
  bool over = false;
  int? _pointer;
  Offset? _origin;

  void _release(int pointer) {
    if (pointer != _pointer) return;
    setState(() {
      _pointer = null;
      _origin = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.disableAnimationsOf(context)) return widget.child;
    return Listener(
      onPointerDown: (event) {
        if (_pointer != null) return;
        setState(() {
          _pointer = event.pointer;
          _origin = event.position;
        });
      },
      onPointerMove: (event) {
        if (_origin != null && (event.position - _origin!).distanceSquared > 100) {
          _release(event.pointer);
        }
      },
      onPointerUp: (event) => _release(event.pointer),
      onPointerCancel: (event) => _release(event.pointer),
      child: MouseRegion(
        onEnter: (_) => setState(() => over = true),
        onExit: (_) => setState(() => over = false),
        child: TweenAnimationBuilder<double>(
          duration: Duration(milliseconds: _pointer == null ? 155 : 85),
          curve: Curves.easeOutCubic,
          tween: Tween(end: _pointer != null ? -1.0 : over ? 1.0 : 0.0),
          child: widget.child,
          builder: (_, t, child) {
            final hover = t > 0 ? t : 0.0;
            return Transform.translate(
              offset: widget.lift ? Offset(0, -2 * hover) : Offset(2 * hover, 0),
              child: Transform.scale(scale: t < 0 ? 1 + .018 * t : 1, child: child),
            );
          },
        ),
      ),
    );
  }
}
