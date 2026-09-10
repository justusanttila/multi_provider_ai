import 'dart:convert';

import '../../models/chat_message.dart';
import '../../models/tool_calling.dart';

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
      'messages': messages.map((m) {
        if (m.toolCalls.isNotEmpty) {
          return {
            'role': m.role,
            'content': m.content.isEmpty ? null : m.content,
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
        return {'role': m.role, 'content': m.content};
      }).toList(),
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
}
