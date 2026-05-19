import '../../models/chat_message.dart';

/// Utility for building common AI API request payloads
class RequestBuilder {
  /// Build standard chat completion payload
  static Map<String, dynamic> buildChatPayload({
    required List<ChatMessage> messages,
    required String model,
    required double temperature,
    required int maxTokens,
    required bool stream,
    Map<String, dynamic>? extraParams,
  }) {
    final Map<String, dynamic> payload = {
      'model': model,
      'messages': messages
          .map((m) => {'role': m.role, 'content': m.content})
          .toList(),
      'temperature': temperature,
      'max_tokens': maxTokens,
      'stream': stream,
    };

    // Add any extra parameters
    if (extraParams != null) {
      payload.addAll(extraParams);
    }

    return payload;
  }

  /// Build payload with streaming options (for Grok)
  static Map<String, dynamic> buildChatPayloadWithStreamOptions({
    required List<ChatMessage> messages,
    required String model,
    required double temperature,
    required int maxTokens,
    required bool stream,
    Map<String, dynamic>? extraParams,
  }) {
    final payload = buildChatPayload(
      messages: messages,
      model: model,
      temperature: temperature,
      maxTokens: maxTokens,
      stream: stream,
      extraParams: extraParams,
    );

    // Include usage data in streaming responses
    if (stream) {
      payload['stream_options'] = {'include_usage': true};
    }

    return payload;
  }

  /// Build raw-prompt completion payload for the `/completions` endpoint.
  ///
  /// Used by non-standard formats (Vicuna, Apache, ChatML, Gemma 3/4) where
  /// the full conversation has been pre-formatted into [prompt].
  static Map<String, dynamic> buildPromptPayload({
    required String prompt,
    required String model,
    required double temperature,
    required int maxTokens,
    required bool stream,
    Map<String, dynamic>? extraParams,
  }) {
    final Map<String, dynamic> payload = {
      'model': model,
      'prompt': prompt,
      'temperature': temperature,
      'max_tokens': maxTokens,
      'stream': stream,
    };

    if (extraParams != null) {
      payload.addAll(extraParams);
    }

    return payload;
  }
}
