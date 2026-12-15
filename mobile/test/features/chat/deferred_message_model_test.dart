import 'package:flutter_test/flutter_test.dart';
import 'package:syntrace/features/chat/data/models/chat_message.dart';

void main() {
  test(
    'working message round trips original question and pending identity',
    () {
      final message = ChatMessage(
        id: 'ai-persisted',
        role: ChatRole.ai,
        content: 'Working',
        timestamp: DateTime.utc(2026),
        isWorking: true,
        replyToQuestion: 'Question',
      );
      final restored = ChatMessage.fromJson(message.toJson());
      expect(restored, message);
      expect(restored.copyWith(content: 'Updated').isWorking, isTrue);
      expect(restored.copyWith(content: 'Updated').replyToQuestion, 'Question');
    },
  );
}
