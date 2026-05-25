import 'chat_message.dart';

/// The result of building an AI context.
///
/// The package now supports only standard chat-message context.
sealed class AIContextResult {
  const AIContextResult();
}

/// Standard chat format: passes `messages:` to the `/chat/completions` endpoint.
final class MessagesContext extends AIContextResult {
  final List<ChatMessage> messages;
  const MessagesContext(this.messages);
}
