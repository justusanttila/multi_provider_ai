import '../models/chat_message.dart';
import '../constants/message_roles.dart';

/// Utility for formatting messages in Vicuna chat format.
///
/// Vicuna uses plain-text `SYSTEM: / USER: / ASSISTANT:` role markers.
/// The full conversation is packed into a single prompt string and sent in
/// the `prompt:` (not `messages:`) field of the completion request.
///
/// Stop tokens: [stopTokens]
class VicunaFormatter {
  const VicunaFormatter._();

  /// Tokens that signal the end of the model's turn.
  ///
  /// Send these as the `stop` parameter to avoid the model generating the next
  /// role label.
  static const List<String> stopTokens = ['</s>', 'USER:', 'SYSTEM:'];

  /// Formats system prompt and conversation messages into Vicuna chat format string.
  static String formatMessages(
    String systemPrompt,
    List<ChatMessage> messages,
  ) {
    final buffer = StringBuffer();
    buffer.writeln('SYSTEM: $systemPrompt');

    for (final msg in messages) {
      if (msg.role == MessageRole.user) {
        buffer.writeln('USER: ${msg.content}');
      } else if (msg.role == MessageRole.assistant) {
        buffer.writeln('ASSISTANT: ${msg.content}');
      }
    }

    final result = buffer.toString();
    return result.endsWith('\n')
        ? result.substring(0, result.length - 1)
        : result;
  }

  /// Formats a list of messages (including system) into Vicuna chat format string.
  static String formatMessagesWithSystem(List<ChatMessage> messages) {
    final buffer = StringBuffer();

    for (final msg in messages) {
      if (msg.role == MessageRole.system) {
        buffer.writeln('SYSTEM: ${msg.content}');
      } else if (msg.role == MessageRole.user) {
        buffer.writeln('USER: ${msg.content}');
      } else if (msg.role == MessageRole.assistant) {
        buffer.writeln('ASSISTANT: ${msg.content}');
      }
    }

    final result = buffer.toString();
    return result.endsWith('\n')
        ? result.substring(0, result.length - 1)
        : result;
  }
}
