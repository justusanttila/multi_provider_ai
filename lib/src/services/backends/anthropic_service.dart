import 'package:dio/dio.dart';
import '../base_ai_service.dart';
import '../../models/chat_message.dart';
import '../../constants/api_config.dart';
import '../../constants/message_roles.dart';
import '../../models/tool_calling.dart';
import '../shared/backend_config.dart';

class AnthropicService extends BaseStreamingAiService {
  AnthropicService({String? baseUrl, required String apiKey})
    : super(
        Dio(
          BaseOptions(
            baseUrl:
                baseUrl ??
                BackendConfig.forBackend(ApiBackend.anthropic).baseUrl,
            headers: {
              'Content-Type': 'application/json',
              ...BackendConfig.forBackend(
                ApiBackend.anthropic,
              ).authStrategy.getHeaders(apiKey),
            },
          ),
        ),
      );

  @override
  Map<String, dynamic> buildRequestPayload({
    required List<ChatMessage> messages,
    required String model,
    required double temperature,
    required int maxTokens,
    required bool stream,
  }) {
    final systemPrompts = messages
        .where((msg) => msg.role == MessageRole.system)
        .map((msg) => msg.content.trim())
        .where((msg) => msg.isNotEmpty)
        .toList();

    final anthropicMessages = messages
        .where((msg) => msg.role != MessageRole.system)
        .map((msg) {
          final role = msg.role == MessageRole.assistant
              ? MessageRole.assistant
              : MessageRole.user;
          return {'role': role, 'content': msg.content};
        })
        .toList();

    final payload = <String, dynamic>{
      'model': model,
      'messages': anthropicMessages,
      'max_tokens': maxTokens,
      'temperature': temperature,
      'stream': stream,
    };

    if (systemPrompts.isNotEmpty) {
      payload['system'] = systemPrompts.join('\n\n');
    }

    return payload;
  }

  @override
  bool get supportsTools => true;

  @override
  Map<String, dynamic> buildToolRequestPayload({
    required List<ChatMessage> messages,
    required String model,
    required List<ToolDefinition> tools,
  }) {
    final payload = buildRequestPayload(
      messages: messages,
      model: model,
      temperature: 0.6,
      maxTokens: 4096,
      stream: false,
    );
    payload['tools'] = [
      for (final tool in tools)
        {
          'name': tool.name,
          'description': tool.description,
          'input_schema': tool.inputSchema,
        },
    ];
    return payload;
  }

  @override
  ToolTurn parseToolTurn(dynamic data) {
    final text = StringBuffer();
    final calls = <ToolCall>[];
    for (final block in (data['content'] as List? ?? const [])) {
      if (block['type'] == 'text') {
        text.write(block['text'] as String? ?? '');
      } else if (block['type'] == 'tool_use') {
        calls.add(
          ToolCall(
            id: block['id'] as String,
            name: block['name'] as String,
            arguments: Map<String, dynamic>.from(
              block['input'] as Map? ?? const {},
            ),
          ),
        );
      }
    }
    return ToolTurn(
      text: text.toString(),
      toolCalls: calls,
      stopReason: data['stop_reason'] as String?,
    );
  }

  @override
  String getChatEndpoint(String model) => '/messages';
}
