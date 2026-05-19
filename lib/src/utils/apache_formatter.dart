import '../models/chat_message.dart';
import '../constants/message_roles.dart';

/// Utility for formatting messages in the Apache / OpenChat "GPT4 Correct"
/// format (used by OpenChat 3.5 and derivatives).
///
/// Format:
/// ```
/// GPT4 Correct User: <system>\n\n<user msg><|end_of_turn|>GPT4 Correct Assistant: <response><|end_of_turn|>
/// GPT4 Correct User: <next user msg><|end_of_turn|>GPT4 Correct Assistant:
/// ```
///
/// The full conversation is packed into a single prompt string and sent in
/// the `prompt:` (not `messages:`) field of the completion request.
///
/// Stop tokens: [stopTokens]
class ApacheFormatter {
  const ApacheFormatter._();

  static const String _eot = '<|end_of_turn|>';
  static const String _userPrefix = 'GPT4 Correct User: ';
  static const String _assistantPrefix = 'GPT4 Correct Assistant:';

  /// Tokens that signal the end of the model's turn.
  static const List<String> stopTokens = [_eot];

  /// Formats [systemPrompt] and [messages] into the Apache/OpenChat prompt
  /// string.
  ///
  /// The [systemPrompt] is prepended (with a blank-line separator) to the
  /// first user message, because this format has no dedicated system role.
  static String format(
    String systemPrompt,
    List<ChatMessage> messages,
  ) {
    final buffer = StringBuffer();
    bool systemWritten = false;

    for (final msg in messages) {
      if (msg.role == MessageRole.user) {
        buffer.write(_userPrefix);
        if (!systemWritten && systemPrompt.isNotEmpty) {
          buffer.write(systemPrompt);
          buffer.write('\n\n');
          systemWritten = true;
        }
        buffer.write(msg.content);
        buffer.write(_eot);
        buffer.write(_assistantPrefix);
        buffer.write(' ');
      } else if (msg.role == MessageRole.assistant) {
        // Replace the trailing space we wrote after the assistant prefix.
        // The buffer already ends with "GPT4 Correct Assistant: " — append the
        // response text, then the end-of-turn marker.
        // (We remove the trailing space first.)
        final built = buffer.toString();
        if (built.endsWith('$_assistantPrefix ')) {
          buffer.clear();
          buffer.write(built.substring(0, built.length - 1)); // remove trailing space
        }
        buffer.write(msg.content);
        buffer.write(_eot);
      }
    }

    // End with the assistant prefix ready for generation (no trailing space).
    final result = buffer.toString();
    if (!result.endsWith(_assistantPrefix) &&
        !result.endsWith('$_assistantPrefix ')) {
      // If the last entry was a user message we already appended the prefix
      // above, so this branch handles an empty conversation.
      if (result.isEmpty && systemPrompt.isNotEmpty) {
        return '$_userPrefix$systemPrompt$_eot$_assistantPrefix';
      }
    }

    // Strip any trailing space after the final assistant prefix.
    return result.endsWith('$_assistantPrefix ')
        ? result.substring(0, result.length - 1)
        : result;
  }
}
