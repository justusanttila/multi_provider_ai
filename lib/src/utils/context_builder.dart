import '../constants/message_roles.dart';
import '../models/ai_context_result.dart';
import '../models/chat_message.dart';

/// Utility for building the final AI context for a request.
///
/// Returns a [MessagesContext] with the conventional multi-message list
/// (system + conversation), suitable for the `messages:` field of a
/// chat-completions endpoint.
class ContextBuilder {
  /// Builds the AI context for the request.
  static AIContextResult buildAIContext({
    required String systemPrompt,
    required List<ChatMessage> messages,
    required String prefix,
    List<ChatMessage> additionalMessages = const [],
    List<ChatMessage> additionalMessagesAfter = const [],
  }) {
    // Filter out border and break markers
    final filtered = messages
        .where(
          (m) =>
              m.role != MessageRole.border && m.role != MessageRole.breakRole,
        )
        .toList();

    final allMessages = [
      ...additionalMessages,
      ...filtered,
      ...additionalMessagesAfter,
    ];

    // Apply prefix to the empty assistant placeholder so generation is seeded
    // from the assistant turn rather than altering user prompts.
    final processedMessages = allMessages.map((m) {
      if (m.role == MessageRole.assistant &&
          prefix.isNotEmpty &&
          m.content.trim().isEmpty) {
        return ChatMessage(
          content: prefix,
          role: m.role,
          timestamp: m.timestamp,
          variantIndex: m.variantIndex,
          promptId: m.promptId,
        )..id = m.id;
      }
      return m;
    }).toList();

    return MessagesContext([
      ChatMessage(content: systemPrompt, role: MessageRole.system),
      ...processedMessages,
    ]);
  }
}

