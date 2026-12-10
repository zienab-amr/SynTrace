import 'dart:convert';

/// Decode SSE frames independently of HTTP chunk and UTF-8 boundaries.
class AssistantSseEvent {
  const AssistantSseEvent(this.name, this.data);

  final String name;
  final Map<String, dynamic> data;

  static Stream<AssistantSseEvent> decode(Stream<List<int>> bytes) async* {
    var name = '';
    final lines = <String>[];
    var length = 0;
    await for (final line
        in bytes.transform(utf8.decoder).transform(const LineSplitter())) {
      if (line.isEmpty) {
        if (lines.isNotEmpty) {
          final value = jsonDecode(lines.join('\n'));
          if (value is! Map<String, dynamic> || name.isEmpty) {
            throw const FormatException('Invalid assistant stream event.');
          }
          yield AssistantSseEvent(name, value);
        }
        name = '';
        lines.clear();
        length = 0;
        continue;
      }
      if (line.startsWith(':')) continue;
      final colon = line.indexOf(':');
      final field = colon < 0 ? line : line.substring(0, colon);
      var value = colon < 0 ? '' : line.substring(colon + 1);
      if (value.startsWith(' ')) value = value.substring(1);
      if (field == 'event') {
        name = value;
      } else if (field == 'data') {
        length += value.length + 1;
        if (length > 4000000) {
          throw const FormatException('Assistant stream event is too large.');
        }
        lines.add(value);
      }
    }
    if (lines.isNotEmpty) {
      throw const FormatException('Incomplete assistant stream event.');
    }
  }
}
