import '../models/chat_message.dart';
import '../constants/message_roles.dart';

/// Utility for formatting messages in Google Gemma chat formats.
///
/// ## Gemma 3
/// Uses `<start_of_turn>` / `<end_of_turn>` tokens.  Gemma 3 has **no**
/// dedicated system role — the system prompt is prepended to the first user
/// message.
/// ```
/// <start_of_turn>user
/// <system_prompt>
///
/// <user_message><end_of_turn>
/// <start_of_turn>model
/// <response><end_of_turn>
/// <start_of_turn>user
/// <next_message><end_of_turn>
/// <start_of_turn>model
/// ```
///
/// ## Gemma 4
/// Uses `<|turn>` / `<turn|>` tokens and **supports** a dedicated `system`
/// turn.
/// ```
/// <|turn>system
/// <system_prompt><turn|>
/// <|turn>user
/// <user_message><turn|>
/// <|turn>model
/// <response><turn|>
/// ...
/// <|turn>model
/// ```
///
/// Both formats pack the full conversation into a single prompt string sent in
/// the `prompt:` (not `messages:`) field of the completion request.
///
/// Thinking tokens (Gemma 4 only): `<|channel>thought\n…<channel|>`
/// Stop tokens: [stopTokensGemma3], [stopTokensGemma4]
class GemmaFormatter {
  const GemmaFormatter._();

  // ─── Gemma 3 ──────────────────────────────────────────────────────────────

  static const String _g3Start = '<start_of_turn>';
  static const String _g3End = '<end_of_turn>';
  static const String _g3User = 'user';
  static const String _g3Model = 'model';

  /// Stop tokens for Gemma 3.
  static const List<String> stopTokensGemma3 = [_g3End];

  /// Formats [systemPrompt] and [messages] into the Gemma 3 prompt string.
  static String formatGemma3(
    String systemPrompt,
    List<ChatMessage> messages,
  ) {
    final buffer = StringBuffer();
    bool systemWritten = false;

    for (final msg in messages) {
      if (msg.role == MessageRole.user) {
        buffer.write('$_g3Start$_g3User\n');
        if (!systemWritten && systemPrompt.isNotEmpty) {
          buffer.write(systemPrompt);
          buffer.write('\n\n');
          systemWritten = true;
        }
        buffer.write(msg.content);
        buffer.write(_g3End);
        buffer.write('\n');
        buffer.write('$_g3Start$_g3Model\n');
      } else if (msg.role == MessageRole.assistant) {
        buffer.write(msg.content);
        buffer.write(_g3End);
        buffer.write('\n');
      }
    }

    // If the last message was from the user, _g3Start model\n was already
    // appended above, so the string is ready for generation.
    // If the conversation is empty but there is a system prompt, prime it.
    if (buffer.isEmpty && systemPrompt.isNotEmpty) {
      buffer.write('$_g3Start$_g3User\n');
      buffer.write(systemPrompt);
      buffer.write(_g3End);
      buffer.write('\n');
      buffer.write('$_g3Start$_g3Model\n');
    }

    return buffer.toString();
  }

  // ─── Gemma 4 ──────────────────────────────────────────────────────────────

  static const String _g4TurnStart = '<|turn>';
  static const String _g4TurnEnd = '<turn|>';
  static const String _g4System = 'system';
  static const String _g4User = 'user';
  static const String _g4Model = 'model';

  /// Stop tokens for Gemma 4.
  static const List<String> stopTokensGemma4 = [_g4TurnEnd];

  /// Thinking channel start token emitted by Gemma 4 when thinking mode is on.
  static const String thinkingStartToken = '<|channel>thought\n';

  /// Thinking channel end token emitted by Gemma 4 when thinking mode is on.
  static const String thinkingEndToken = '<channel|>';

  /// Formats [systemPrompt] and [messages] into the Gemma 4 prompt string.
  static String formatGemma4(
    String systemPrompt,
    List<ChatMessage> messages,
  ) {
    final buffer = StringBuffer();

    if (systemPrompt.isNotEmpty) {
      buffer.write('$_g4TurnStart$_g4System\n');
      buffer.write(systemPrompt);
      buffer.write(_g4TurnEnd);
      buffer.write('\n');
    }

    for (final msg in messages) {
      if (msg.role == MessageRole.user) {
        buffer.write('$_g4TurnStart$_g4User\n');
        buffer.write(msg.content);
        buffer.write(_g4TurnEnd);
        buffer.write('\n');
        buffer.write('$_g4TurnStart$_g4Model\n');
      } else if (msg.role == MessageRole.assistant) {
        buffer.write(msg.content);
        buffer.write(_g4TurnEnd);
        buffer.write('\n');
      }
    }

    // If the conversation is empty, still prime the model turn.
    if (buffer.toString().isEmpty ||
        !buffer.toString().trimRight().endsWith('$_g4TurnStart$_g4Model')) {
      if (messages.isEmpty) {
        buffer.write('$_g4TurnStart$_g4Model\n');
      }
    }

    return buffer.toString();
  }
}
