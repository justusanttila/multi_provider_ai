import 'dart:convert';

import '../../models/chat_message.dart';
import '../../models/sampling_settings.dart';
import '../../models/tool_calling.dart';

/// Utility for building common AI API request payloads
class RequestBuilder {
  /// Build standard chat completion payload.
  ///
  /// [sendTemperature] is off for providers whose current models refuse a
  /// temperature other than their own; [maxTokensField] names the output
  /// limit where a provider has renamed it. With [returnReasoning], the
  /// assistant messages of the turn in progress (those after the last user
  /// message) carry their reasoning back as `reasoning_content`, as
  /// DeepSeek's thinking mode asks for during a tool loop; reasoning from
  /// finished turns stays out, so long chats don't grow with it.
  static Map<String, dynamic> buildChatPayload({
    required List<ChatMessage> messages,
    required String model,
    required double temperature,
    required int maxTokens,
    required bool stream,
    Map<String, dynamic>? extraParams,
    bool sendTemperature = true,
    String maxTokensField = 'max_tokens',
    bool returnReasoning = false,
    SamplingSettings sampling = SamplingSettings.none,
  }) {
    final turnStart = messages.lastIndexWhere((m) => m.role == 'user') + 1;
    String? reasoningOf(int index) {
      if (!returnReasoning || index < turnStart) return null;
      final thinking = messages[index].thinkingContent;
      return thinking == null || thinking.isEmpty ? null : thinking;
    }

    final Map<String, dynamic> payload = {
      'model': model,
      'messages': [
        for (final (index, m) in messages.indexed)
          _message(m, reasoningOf(index)),
      ],
      if (sendTemperature) 'temperature': temperature,
      ...sampling.toOpenAiFields(),
      maxTokensField: maxTokens,
      'stream': stream,
    };

    // Add any extra parameters
    if (extraParams != null) {
      payload.addAll(extraParams);
    }

    return payload;
  }

  static Map<String, dynamic> _message(ChatMessage m, String? reasoning) {
    if (m.toolCalls.isNotEmpty) {
      return {
        'role': m.role,
        'content': m.content.isEmpty ? null : m.content,
        'reasoning_content': ?reasoning,
        'tool_calls': [
          for (final call in m.toolCalls)
            {
              'id': call.id,
              'type': 'function',
              'function': {
                'name': call.name,
                'arguments': jsonEncode(call.arguments),
              },
            },
        ],
      };
    }
    if (m.role == 'tool') {
      return {
        'role': 'tool',
        'tool_call_id': m.toolCallId,
        'content': m.content,
      };
    }
    return {
      'role': m.role,
      'content': m.content,
      'reasoning_content': ?reasoning,
    };
  }

  /// OpenAI-compatible function definitions. OpenAI, Azure, OpenRouter and
  /// compatible backends all use this representation.
  static List<Map<String, dynamic>> buildTools(List<ToolDefinition> tools) => [
    for (final tool in tools)
      {
        'type': 'function',
        'function': {
          'name': tool.name,
          'description': tool.description,
          'parameters': tool.inputSchema,
        },
      },
  ];

  static dynamic buildToolChoice(ToolChoice choice) => switch (choice) {
    ToolChoiceAuto() => 'auto',
    ToolChoiceNone() => 'none',
    ToolChoiceRequired() => 'required',
    ToolChoiceNamed(:final name) => {
      'type': 'function',
      'function': {'name': name},
    },
  };

  /// Build payload with streaming options (for Grok)
  static Map<String, dynamic> buildChatPayloadWithStreamOptions({
    required List<ChatMessage> messages,
    required String model,
    required double temperature,
    required int maxTokens,
    required bool stream,
    Map<String, dynamic>? extraParams,
    SamplingSettings sampling = SamplingSettings.none,
  }) {
    final payload = buildChatPayload(
      messages: messages,
      model: model,
      temperature: temperature,
      maxTokens: maxTokens,
      stream: stream,
      extraParams: extraParams,
      sampling: sampling,
    );

    // Include usage data in streaming responses
    if (stream) {
      payload['stream_options'] = {'include_usage': true};
    }

    return payload;
  }
}
