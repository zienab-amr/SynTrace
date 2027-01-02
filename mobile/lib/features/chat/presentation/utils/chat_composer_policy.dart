import 'package:material_ui/material_ui.dart';

class ChatComposerPolicy {
  ChatComposerPolicy._();

  static TextEditingValue insert(TextEditingValue current, String text) {
    final selection = current.selection;
    final length = current.text.length;
    final start = selection.isValid
        ? selection.start.clamp(0, length).toInt()
        : length;
    final end = selection.isValid
        ? selection.end.clamp(0, length).toInt()
        : length;
    return TextEditingValue(
      text: current.text.replaceRange(start, end, text),
      selection: TextSelection.collapsed(offset: start + text.length),
    );
  }

  /// Visual reveal of an already received response, not transport streaming.
  /// Bound frame count for long answers and preserve Unicode grapheme clusters.
  static Iterable<String> chunks(String text) sync* {
    final points = text.characters.toList(growable: false);
    final size = (points.length / 480).ceil().clamp(1, 1000000).toInt();
    for (var i = 0; i < points.length; i += size) {
      final end = (i + size).clamp(0, points.length).toInt();
      yield points.sublist(i, end).join();
    }
  }
}
