import 'dart:async';
import 'package:material_ui/material_ui.dart';

class MeetingDuration extends StatefulWidget {
  const MeetingDuration({
    super.key,
    required this.startedAt,
    this.endedAt,
    this.elapsed,
    this.style,
  });
  final Stopwatch? elapsed;
  final TextStyle? style;
  final DateTime? startedAt, endedAt;
  @override
  State<MeetingDuration> createState() => _MeetingDurationState();
}

class _MeetingDurationState extends State<MeetingDuration> {
  Timer? _timer;
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncTimer();
  }

  @override
  void didUpdateWidget(covariant MeetingDuration oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncTimer();
  }

  void _syncTimer() {
    final visible = TickerMode.valuesOf(context).enabled;
    if (!visible || widget.endedAt != null ||
        (widget.startedAt == null && widget.elapsed == null)) {
      _timer?.cancel();
      _timer = null;
      return;
    }
    _timer ??= Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final start = widget.startedAt;
    if (start == null && widget.elapsed == null) return const Text('--:--');
    final duration = start == null
        ? widget.elapsed!.elapsed
        : (widget.endedAt ?? DateTime.now()).difference(start);
    final seconds = duration.isNegative ? 0 : duration.inSeconds;
    String two(int n) => n.toString().padLeft(2, '0');
    return Text(
      '${two(seconds ~/ 3600)}:${two(seconds ~/ 60 % 60)}:${two(seconds % 60)}',
      maxLines: 1,
      style: (widget.style ?? const TextStyle()).copyWith(
        fontFeatures: const [FontFeature.tabularFigures()],
      ),
    );
  }
}
