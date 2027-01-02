import 'package:material_ui/material_ui.dart';
import 'package:syntrace/shared/widgets/design_system/workspace_motion.dart';
import 'package:syntrace/shared/widgets/logo_mark.dart';

class AuthBrandingPanel extends StatelessWidget {
  const AuthBrandingPanel({super.key});

  static const _mint = Color(0xff56e5da);

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: const BoxDecoration(
        gradient: RadialGradient(
          center: Alignment(.1, .46),
          radius: .76,
          colors: [Color(0xff103e57), Color(0xff0a203c), Color(0xff081a33)],
        ),
      ),
      child: LayoutBuilder(
        builder: (context, box) {
          final inset = (box.maxWidth * .085).clamp(24.0, 72.0).toDouble();
          return Center(
            child: SingleChildScrollView(
              padding: EdgeInsets.symmetric(horizontal: inset, vertical: 28),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 590),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Row(
                      children: [
                        LogoMark(size: 40),
                        SizedBox(width: 10),
                        Flexible(
                          child: Text('SynTrace', style: TextStyle(
                            fontSize: 21, fontWeight: FontWeight.w700,
                            color: Colors.white, letterSpacing: -.5,
                          )),
                        ),
                      ],
                    ),
                    const SizedBox(height: 38),
                    const Text('PROJECT INTELLIGENCE', style: TextStyle(
                      color: _mint, fontSize: 11, letterSpacing: 1.6,
                      fontWeight: FontWeight.w700,
                    )),
                    const SizedBox(height: 12),
                    Text.rich(
                      const TextSpan(text: 'Connect your\n', children: [
                        TextSpan(text: 'engineering graph.',
                            style: TextStyle(color: _mint)),
                      ]),
                      style: TextStyle(
                        fontSize: box.maxWidth > 640 ? 50 : 38,
                        fontWeight: FontWeight.w700, height: 1.12,
                        letterSpacing: -1.35, color: Colors.white,
                      ),
                    ),
                    const SizedBox(height: 16),
                    const Text(
                      'Follow a decision from the meeting notes to a Jira '
                      'issue and the code that shipped it.',
                      style: TextStyle(
                        color: Color(0xffbfd2e8), fontSize: 15, height: 1.55,
                      ),
                    ),
                    const SizedBox(height: 22),
                    const WorkspaceArrival(
                      index: 2,
                      child: ExcludeSemantics(
                        child: RepaintBoundary(
                          child: AspectRatio(
                            aspectRatio: 2.05,
                            child: CustomPaint(
                              painter: _Network(),
                              child: Stack(
                                alignment: Alignment.center,
                                children: [
                                  _Node(-.83, -.54, Icons.forum_outlined),
                                  _Node(-.69, .65, Icons.task_alt_outlined),
                                  _Node(.73, -.64, Icons.code_rounded),
                                  _Node(.84, .49, Icons.hub_outlined),
                                  DecoratedBox(
                                    decoration: BoxDecoration(
                                      shape: BoxShape.circle,
                                      color: Color(0xff123352),
                                      border: Border.fromBorderSide(
                                        BorderSide(color: Color(0xff39c6cc)),
                                      ),
                                    ),
                                    child: Padding(
                                      padding: EdgeInsets.all(12),
                                      child: LogoMark(size: 54),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

class _Node extends StatelessWidget {
  const _Node(this.x, this.y, this.icon);
  final double x, y;
  final IconData icon;

  @override
  Widget build(BuildContext context) => Align(
    alignment: Alignment(x, y),
    child: DecoratedBox(
      decoration: BoxDecoration(
        border: Border.all(color: const Color(0xff396280)),
        color: const Color(0xff112e50),
        borderRadius: BorderRadius.circular(13),
      ),
      child: SizedBox.square(
        dimension: 48,
        child: Icon(icon, color: const Color(0xffa0e7f7), size: 23),
      ),
    ),
  );
}

class _Network extends CustomPainter {
  const _Network();

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final dot = Paint()..color = const Color(0x2647c8df);
    for (double x = 8; x < size.width; x += 18) {
      for (double y = 8; y < size.height; y += 18) {
        canvas.drawCircle(Offset(x, y), 1, dot);
      }
    }
    final stroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.4
      ..color = const Color(0x775be6e4);
    for (final pos in const [
      Alignment(-.83, -.54), Alignment(-.69, .65),
      Alignment(.73, -.64), Alignment(.84, .49),
    ]) {
      final end = pos.alongSize(Size(size.width - 48, size.height - 48)) +
          const Offset(24, 24);
      final mid = (center.dx + end.dx) / 2;
      final curve = Path()
        ..moveTo(center.dx, center.dy)
        ..cubicTo(mid, center.dy, mid, end.dy, end.dx, end.dy);
      canvas.drawPath(curve, stroke);
      canvas.drawCircle((center + end) / 2, 3, Paint()..color = AuthBrandingPanel._mint);
    }
    stroke.color = const Color(0x384bc3da);
    canvas.drawCircle(center, 53, stroke);
    canvas.drawCircle(center, 67, stroke);
  }

  @override
  bool shouldRepaint(_Network oldDelegate) => false;
}
