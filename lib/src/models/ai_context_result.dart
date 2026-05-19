import 'chat_message.dart';

/// The result of building an AI context, representing either a structured
/// messages list (for standard chat APIs) or a raw pre-formatted prompt string
/// (for completion APIs with non-standard formats such as Vicuna, ChatML, etc.).
sealed class AIContextResult {
  const AIContextResult();
}

/// Standard chat format: passes `messages:` to the `/chat/completions` endpoint.
final class MessagesContext extends AIContextResult {
  final List<ChatMessage> messages;
  const MessagesContext(this.messages);
}

/// Raw prompt format: passes `prompt:` to the `/completions` endpoint.
///
/// Used by non-standard formats (Vicuna, Apache/OpenChat, ChatML, Gemma 3/4)
/// where the full conversation has already been serialised into a single string.
final class PromptContext extends AIContextResult {
  final String prompt;
  const PromptContext(this.prompt);
}
