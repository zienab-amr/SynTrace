import 'package:flutter_test/flutter_test.dart';
import 'package:syntrace/features/chat/data/models/assistant_cancellation.dart';
import 'package:syntrace/features/chat/data/models/chat_message.dart';

void main() {
  final response = {
    'conversationId': 'c',
    'messageId': 'm',
    'clientMessageId': 'r',
    'status': 'cancelled',
    'aiCancellationAcknowledged': false,
  };
  test('server confirmation differs from AI acknowledgement', () {
    final result = AssistantCancellation.fromJson(
      response,
      expectedClientId: 'r',
    );
    expect(result.aiAcknowledged, isFalse);
    expect(result.messageId, 'm');
    expect(
      () =>
          AssistantCancellation.fromJson(response, expectedMessageId: 'other'),
      throwsFormatException,
    );
    expect(
      () => AssistantCancellation.fromJson({...response, 'status': 'working'}),
      throwsFormatException,
    );
  });
  test('cancellation routes address exactly one turn', () {
    expect(
      AssistantCancellation.byRequest('r'),
      '/assistant/requests/r/cancel',
    );
    expect(
      AssistantCancellation.byMessage('c', 'm'),
      '/assistant/conversations/c/messages/m/cancel',
    );
  });
  test('cancelled message survives local serialization', () {
    final message = ChatMessage(
      id: 'ai-m',
      role: ChatRole.ai,
      content: 'Generation cancelled.',
      timestamp: DateTime.utc(2026),
      isCancelled: true,
    );
    expect(ChatMessage.fromJson(message.toJson()), message);
    expect(message.copyWith(content: 'Cancelled').isCancelled, isTrue);
    expect(message.isWorking, isFalse);
    expect(message.hasError, isFalse);
  });
}
