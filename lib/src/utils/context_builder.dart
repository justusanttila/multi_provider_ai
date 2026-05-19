import '../constants/message_format.dart';
import '../constants/message_roles.dart';
import '../models/ai_context_result.dart';
import '../models/chat_message.dart';
import 'vicuna_formatter.dart';
import 'apache_formatter.dart';
import 'chatml_formatter.dart';
import 'gemma_formatter.dart';

/// Utility for building the final AI context for a request.
///
/// For [MessageFormat.standard], returns a [MessagesContext] with the
/// conventional multi-message list (system + conversation), suitable for the
/// `messages:` field of a chat-completions endpoint.
///
/// For all other (alternative) formats the full conversation — including the
/// system prompt — is serialised into a single formatted string and returned
/// as a [PromptContext].  The string should be sent to a raw completions
/// endpoint using the `prompt:` field.
class ContextBuilder {
  /// Builds the AI context for the request.
  ///
  /// For [MessageFormat.standard]: returns [MessagesContext] with
  /// `[system, ...conversation]`.
  ///
  /// For alternative formats ([MessageFormat.vicuna], [MessageFormat.apache],
  /// [MessageFormat.chatML], [MessageFormat.gemma3], [MessageFormat.gemma4]):
  /// returns [PromptContext] with the entire conversation serialised into a
  /// single string according to the chosen format's spec.
  static AIContextResult buildAIContext({
    required String systemPrompt,
    required List<ChatMessage> messages,
    required MessageFormat messageFormat,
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

    // Apply prefix to user messages
    final processedMessages = allMessages.map((m) {
      if (m.role == MessageRole.user) {
        final content =
            prefix.isNotEmpty ? '$prefix ${m.content}' : m.content;
        return ChatMessage(
          content: content,
          role: m.role,
          timestamp: m.timestamp,
          variantIndex: m.variantIndex,
          promptId: m.promptId,
        )..id = m.id;
      }
      return m;
    }).toList();

    switch (messageFormat) {
      case MessageFormat.standard:
        return MessagesContext([
          ChatMessage(content: systemPrompt, role: MessageRole.system),
          ...processedMessages,
        ]);

      case MessageFormat.vicuna:
        final messagesWithSystem = [
          ChatMessage(content: systemPrompt, role: MessageRole.system),
          ...processedMessages,
        ];
        final prompt =
            VicunaFormatter.formatMessagesWithSystem(messagesWithSystem);
        return PromptContext(prompt);

      case MessageFormat.apache:
        return PromptContext(
            ApacheFormatter.format(systemPrompt, processedMessages));

      case MessageFormat.chatML:
        return PromptContext(
            ChatMLFormatter.format(systemPrompt, processedMessages));

      case MessageFormat.gemma3:
        return PromptContext(
            GemmaFormatter.formatGemma3(systemPrompt, processedMessages));

      case MessageFormat.gemma4:
        return PromptContext(
            GemmaFormatter.formatGemma4(systemPrompt, processedMessages));
    }
  }
}

