import '../models/chat_message.dart';
import '../constants/message_roles.dart';

/// Utility for formatting messages in ChatML format.
///
/// ChatML uses `<|im_start|>` / `<|im_end|>` special tokens to delimit turns.
/// Format example:
/// ```
/// <|im_start|>system
/// You are a helpful assistant.<|im_end|>
/// <|im_start|>user
/// Hello!<|im_end|>
/// <|im_start|>assistant
/// Hi there!<|im_end|>
/// <|im_start|>user
/// How are you?<|im_end|>
/// <|im_start|>assistant
/// ```
///
/// The full conversation is packed into a single prompt string and sent in
/// the `prompt:` (not `messages:`) field of the completion request.
///
/// Stop tokens: [stopTokens]
class ChatMLFormatter {
  const ChatMLFormatter._();

  static const String _start = '<|im_start|>';
  static const String _end = '<|im_end|>';

  /// Tokens that signal the end of the model's turn.
  static const List<String> stopTokens = [_end];

  /// Formats [systemPrompt] and [messages] into the ChatML prompt string.
  static String format(
    String systemPrompt,
    List<ChatMessage> messages,
  ) {
    final buffer = StringBuffer();

    if (systemPrompt.isNotEmpty) {
      buffer.write('$_start${MessageRole.system}\n');
      buffer.write(systemPrompt);
      buffer.write(_end);
      buffer.write('\n');
    }

    for (final msg in messages) {
      if (msg.role == MessageRole.user) {
        buffer.write('$_start${MessageRole.user}\n');
        buffer.write(msg.content);
        buffer.write(_end);
        buffer.write('\n');
      } else if (msg.role == MessageRole.assistant) {
        buffer.write('$_start${MessageRole.assistant}\n');
        buffer.write(msg.content);
        buffer.write(_end);
        buffer.write('\n');
      }
    }

    // End with the assistant header so the model begins generating a reply.
    buffer.write('$_start${MessageRole.assistant}\n');

    return buffer.toString();
  }
}
