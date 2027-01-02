import 'dart:math' as math;
import 'package:material_ui/material_ui.dart';

/// Purely illustrative onboarding art; it never represents live workspace data.
class IntroScene extends StatefulWidget {
  const IntroScene({super.key, required this.index, required this.active});
  final int index;
  final bool active;

  @override
  State<IntroScene> createState() => _IntroSceneState();
}

class _IntroSceneState extends State<IntroScene>
    with SingleTickerProviderStateMixin {
  late final AnimationController _progress = AnimationController(
    vsync: this, duration: const Duration(milliseconds: 980),
  );
  bool? _playing;

  void _sync() {
    final enabled = widget.active && !MediaQuery.disableAnimationsOf(context);
    if (_playing == enabled) return;
    _playing = enabled;
    if (enabled) {
      _progress.forward(from: 0);
    } else {
      _progress.value = 1;
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void didUpdateWidget(covariant IntroScene oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.index != oldWidget.index) _playing = null;
    _sync();
  }

  @override
  void dispose() {
    _progress.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final index = widget.index;
    return Semantics(
      image: true,
      label: const [
        'Connected workspace illustration',
        'From meeting to actionable requirements illustration',
        'Engineering evidence trace illustration',
      ][index],
      child: ClipRRect(
        borderRadius: BorderRadius.circular(20),
        child: ColoredBox(
          color: const Color(0xFF071525),
          child: RepaintBoundary(
            child: CustomPaint(
              painter: _ScenePainter(index, _progress),
              child: const SizedBox.expand(),
            ),
          ),
        ),
      ),
    );
  }
}

class _ScenePainter extends CustomPainter {
  _ScenePainter(this.scene, this.animation) : super(repaint: animation);
  final int scene;
  final Animation<double> animation;
  double get progress => animation.value;
  static const blue = Color(0xFF36A3FF);
  static const mint = Color(0xFF26E0BB);
  static const ink = Color(0xFF0C2035);
  static const white = Color(0xFFF2F9FF);
  static const dim = Color(0xFF9BB5CB);

  double phase(double start, double end) => Curves.easeOutCubic.transform(
    ((progress - start) / (end - start)).clamp(0.0, 1.0).toDouble(),
  );

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final bounds = Offset.zero & size;
    canvas.drawRect(
      bounds,
      Paint()
        ..shader = const RadialGradient(
          center: Alignment(.3, -.4),
          radius: 1.15,
          colors: [Color(0xFF173C50), Color(0xFF071525)],
        ).createShader(bounds),
    );
    final scale = math.min(size.width / 360, size.height / 340);
    canvas.save();
    canvas.translate(
      (size.width - 360 * scale) / 2,
      (size.height - 340 * scale) / 2,
    );
    canvas.scale(scale);
    final grid = Paint()
      ..color = const Color(0xFF294256).withValues(alpha: .34)
      ..strokeWidth = .6;
    for (var x = 0.0; x <= 360; x += 20) {
      canvas.drawLine(Offset(x, 0), Offset(x, 340), grid);
    }
    for (var y = 0.0; y <= 340; y += 20) {
      canvas.drawLine(Offset(0, y), Offset(360, y), grid);
    }
    _label(canvas, 'SYNTRACE  /  INTELLIGENCE', const Offset(18, 18), 9, dim);
    _label(canvas, '0${scene + 1} / 03', const Offset(296, 18), 10, mint);
    if (scene == 0) {
      _connect(canvas);
    } else if (scene == 1) {
      _decisions(canvas);
    } else {
      _trace(canvas);
    }
    canvas.restore();
  }

  void _label(
    Canvas c,
    String text,
    Offset at,
    double size,
    Color color, {
    bool bold = false,
  }) {
    final painter = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(
          color: color,
          fontSize: size,
          fontWeight: bold ? FontWeight.w700 : FontWeight.w500,
          letterSpacing: .2,
        ),
      ),
      textDirection: TextDirection.ltr,
      maxLines: 1,
    )..layout();
    painter.paint(c, at);
    painter.dispose();
  }

  void _path(Canvas c, Offset from, Offset to, double t) {
    final path = Path()
      ..moveTo(from.dx, from.dy)
      ..cubicTo(
        from.dx + (to.dx - from.dx) * .45,
        from.dy,
        to.dx - (to.dx - from.dx) * .45,
        to.dy,
        to.dx,
        to.dy,
      );
    c.drawPath(
      path,
      Paint()
        ..color = const Color(0xFF345069)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.6,
    );
    if (t <= 0) return;
    final metric = path.computeMetrics().first;
    final distance = metric.length * t;
    c.drawPath(
      metric.extractPath(0, distance),
      Paint()
        ..shader = const LinearGradient(
          colors: [blue, mint],
        ).createShader(Rect.fromPoints(from, to).inflate(1))
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.4
        ..strokeCap = StrokeCap.round,
    );
    final pos = metric.getTangentForOffset(distance)?.position;
    if (pos != null && t > 0) {
      c.drawCircle(pos, 7, Paint()..color = mint.withValues(alpha: .13));
      c.drawCircle(pos, 2.8, Paint()..color = mint);
    }
  }

  void _card(
    Canvas c,
    Rect rect,
    String title,
    String subtitle,
    Color accent,
    double t, {
    IconData icon = Icons.hub_outlined,
  }) {
    if (t <= 0) return;
    c.save();
    c.translate(0, 12 * (1 - t));
    final shape = RRect.fromRectAndRadius(rect, const Radius.circular(13));
    c.drawRRect(shape, Paint()..color = ink.withValues(alpha: t));
    c.drawRRect(
      shape,
      Paint()
        ..color = accent.withValues(alpha: .55 * t)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2,
    );
    final symbol = TextPainter(
      text: TextSpan(
        text: String.fromCharCode(icon.codePoint),
        style: TextStyle(
          fontFamily: icon.fontFamily,
          package: icon.fontPackage,
          fontSize: 18,
          color: accent.withValues(alpha: t),
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    symbol.paint(c, rect.topLeft + const Offset(10, 12));
    symbol.dispose();
    _label(
      c,
      title,
      rect.topLeft + const Offset(35, 9),
      11,
      white.withValues(alpha: t),
      bold: true,
    );
    _label(
      c,
      subtitle,
      rect.topLeft + const Offset(35, 25),
      8,
      dim.withValues(alpha: t),
    );
    c.restore();
  }

  void _connect(Canvas c) {
    const center = Offset(180, 164);
    for (var i = 0; i < 3; i++) {
      c.drawCircle(
        center,
        42.0 + 26 * i,
        Paint()
          ..color = blue.withValues(alpha: .13)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1,
      );
    }
    const points = [
      Offset(72, 80),
      Offset(286, 80),
      Offset(72, 250),
      Offset(286, 250),
    ];
    for (var i = 0; i < points.length; i++) {
      _path(c, points[i], center, phase(.12 + i * .09, .65 + i * .07));
    }
    final reveal = phase(.08, .45);
    c.drawCircle(
      center,
      46 * reveal,
      Paint()..color = mint.withValues(alpha: .08),
    );
    c.drawCircle(
      center,
      34 * reveal,
      Paint()
        ..shader = const LinearGradient(
          colors: [blue, mint],
        ).createShader(Rect.fromCircle(center: center, radius: 34)),
    );
    c.drawCircle(center, 30 * reveal, Paint()..color = ink);
    if (reveal > .8) {
      _label(c, 'AI', const Offset(168, 151), 22, white, bold: true);
    }
    _card(
      c,
      const Rect.fromLTWH(14, 53, 116, 48),
      'Jira',
      'Work items',
      blue,
      phase(0, .3),
      icon: Icons.assignment_outlined,
    );
    _card(
      c,
      const Rect.fromLTWH(230, 53, 116, 48),
      'GitHub',
      'Code context',
      mint,
      phase(.12, .42),
      icon: Icons.code_rounded,
    );
    _card(
      c,
      const Rect.fromLTWH(14, 230, 116, 48),
      'Meetings',
      'Decisions',
      mint,
      phase(.24, .54),
      icon: Icons.forum_outlined,
    );
    _card(
      c,
      const Rect.fromLTWH(230, 230, 116, 48),
      'Knowledge',
      'Sources',
      blue,
      phase(.36, .66),
      icon: Icons.description_outlined,
    );
    _label(
      c,
      'ONE CONNECTED WORKSPACE',
      const Offset(99, 306),
      10,
      mint.withValues(alpha: phase(.65, 1)),
      bold: true,
    );
  }

  void _decisions(Canvas c) {
    final t = phase(0, .4);
    const note = Rect.fromLTWH(34, 45, 292, 92);
    c.drawRRect(
      RRect.fromRectAndRadius(note, const Radius.circular(15)),
      Paint()..color = ink.withValues(alpha: t),
    );
    _label(
      c,
      'MEETING CONTEXT',
      const Offset(50, 58),
      10,
      mint.withValues(alpha: t),
      bold: true,
    );
    for (var i = 0; i < 3; i++) {
      final line = phase(.08 + i * .08, .32 + i * .08);
      c.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(50, 80 + i * 15, (240.0 - i * 32) * line, 5),
          const Radius.circular(3),
        ),
        Paint()..color = dim.withValues(alpha: .6),
      );
    }
    _path(c, const Offset(180, 137), const Offset(180, 174), phase(.35, .58));
    _card(
      c,
      const Rect.fromLTWH(100, 151, 160, 48),
      'AI analysis',
      'Extract context',
      mint,
      phase(.33, .6),
      icon: Icons.auto_awesome_outlined,
    );
    _path(c, const Offset(180, 199), const Offset(93, 235), phase(.55, .8));
    _path(c, const Offset(180, 199), const Offset(267, 235), phase(.58, .85));
    _card(
      c,
      const Rect.fromLTWH(16, 230, 154, 54),
      'Requirement',
      'Preserve the why',
      blue,
      phase(.65, .9),
      icon: Icons.checklist_rounded,
    );
    _card(
      c,
      const Rect.fromLTWH(190, 230, 154, 54),
      'Jira draft',
      'Review & approve',
      mint,
      phase(.72, 1),
      icon: Icons.task_alt_rounded,
    );
    _label(
      c,
      'FROM CONVERSATION TO CONTEXT',
      const Offset(78, 306),
      9,
      dim.withValues(alpha: phase(.7, 1)),
    );
  }

  void _trace(Canvas c) {
    const items = [
      ('Requirement', 'Approved context', Icons.description_outlined),
      ('Code evidence', 'Connected changes', Icons.code_rounded),
      ('Testing', 'Verified results', Icons.science_outlined),
      ('Delivery', 'Review evidence', Icons.verified_outlined),
    ];
    for (var i = 0; i < 4; i++) {
      final y = 50.0 + 65 * i;
      final t = phase(i * .15, .4 + i * .15);
      if (i > 0) {
        _path(
          c,
          Offset(49, y - 40),
          Offset(49, y + 24),
          phase(i * .15, .4 + i * .15),
        );
      }
      c.drawCircle(Offset(49, y + 24), 13, Paint()..color = ink);
      c.drawCircle(
        Offset(49, y + 24),
        11,
        Paint()
          ..color = (i.isEven ? blue : mint).withValues(alpha: t)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2,
      );
      _label(c, '0${i + 1}', Offset(43, y + 19), 9, white.withValues(alpha: t));
      _path(c, Offset(62, y + 24), Offset(80, y + 24), t);
      _card(
        c,
        Rect.fromLTWH(80, y, 244, 48),
        items[i].$1,
        items[i].$2,
        i.isEven ? blue : mint,
        t,
        icon: items[i].$3,
      );
    }
    _label(
      c,
      'FOLLOW THE EVIDENCE',
      const Offset(112, 316),
      10,
      mint.withValues(alpha: phase(.75, 1)),
      bold: true,
    );
  }

  @override
  bool shouldRepaint(covariant _ScenePainter oldDelegate) =>
      oldDelegate.scene != scene || oldDelegate.animation != animation;
}
