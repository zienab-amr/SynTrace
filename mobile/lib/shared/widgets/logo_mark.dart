import 'package:material_ui/material_ui.dart';

class LogoMark extends StatelessWidget {
  final double size;
  const LogoMark({super.key, this.size = 32});
  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: size,
    child: Image.asset('assets/icons/syntrace-mark.webp', fit: BoxFit.contain),
  );
}
