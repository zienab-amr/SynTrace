import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:syntrace/features/chat/data/services/assistant_sse.dart';

void main() {
  test('decodes split UTF-8 and frame boundaries in order', () async {
    final bytes = utf8.encode(
      ': heartbeat\r\n\r\nevent: started\r\ndata: {"correlationId":"c"}\r\n\r\n'
      'event: delta\ndata: {"text":"مرحبا"}\n\n'
      'event: completed\ndata: {"answer":"final"}\n\n',
    );
    final events = await AssistantSseEvent.decode(
      Stream.fromIterable(bytes.map((b) => [b])),
    ).toList();
    expect(events.map((e) => e.name), ['started', 'delta', 'completed']);
    expect(events[1].data['text'], 'مرحبا');
    expect(events[2].data['answer'], 'final');
  });

  test('joins multiple data lines', () async {
    final events = await AssistantSseEvent.decode(
      Stream.value(utf8.encode('event: delta\ndata: {\ndata: "text":"x"}\n\n')),
    ).toList();
    expect(events.single.data['text'], 'x');
  });

  test('rejects a truncated frame', () async {
    final events = AssistantSseEvent.decode(
      Stream.value(
        utf8.encode('event: completed\ndata: {"answer":"partial"}\n'),
      ),
    );
    await expectLater(events.toList(), throwsFormatException);
  });
}
