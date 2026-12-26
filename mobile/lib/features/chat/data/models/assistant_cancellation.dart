class AssistantCancellation {
  final String conversationId, messageId;
  final String? clientMessageId;
  final bool aiAcknowledged;
  const AssistantCancellation._(
    this.conversationId,
    this.messageId,
    this.clientMessageId,
    this.aiAcknowledged,
  );

  static String byRequest(String clientMessageId) =>
      '/assistant/requests/${Uri.encodeComponent(clientMessageId)}/cancel';
  static String byMessage(String conversationId, String messageId) =>
      '/assistant/conversations/${Uri.encodeComponent(conversationId)}/messages/${Uri.encodeComponent(messageId)}/cancel';

  factory AssistantCancellation.fromJson(
    Object? raw, {
    String? expectedClientId,
    String? expectedConversationId,
    String? expectedMessageId,
  }) {
    if (raw is! Map ||
        raw['status'] != 'cancelled' ||
        raw['conversationId'] is! String ||
        (raw['conversationId'] as String).isEmpty ||
        raw['messageId'] is! String ||
        (raw['messageId'] as String).isEmpty ||
        (raw['clientMessageId'] != null && raw['clientMessageId'] is! String) ||
        raw['aiCancellationAcknowledged'] is! bool ||
        (expectedClientId != null &&
            raw['clientMessageId'] != expectedClientId) ||
        (expectedConversationId != null &&
            raw['conversationId'] != expectedConversationId) ||
        (expectedMessageId != null && raw['messageId'] != expectedMessageId)) {
      throw const FormatException(
        'Cancellation was not confirmed for this request.',
      );
    }
    return AssistantCancellation._(
      raw['conversationId'] as String,
      raw['messageId'] as String,
      raw['clientMessageId'] as String?,
      raw['aiCancellationAcknowledged'] as bool,
    );
  }
}
