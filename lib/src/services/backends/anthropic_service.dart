import 'package:dio/dio.dart';
import '../base_ai_service.dart';
import '../../models/chat_message.dart';
import '../../constants/api_config.dart';
import '../../constants/message_roles.dart';
import '../../models/tool_calling.dart';
import '../shared/backend_config.dart';
import '../tool_capabilities.dart';
import '../tool_failures.dart';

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
  ToolCapabilities get toolCapabilities => ToolCapabilities.anthropic;

  @override
  Map<String, dynamic> buildToolRequestPayload({
    required List<ChatMessage> messages,
    required String model,
    required List<ToolDefinition> tools,
    ToolChoice toolChoice = const ToolChoice.auto(),
    double temperature = 0.6,
    int maxTokens = 4096,
    bool stream = false,
  }) {
    final systemPrompts = messages
        .where((message) => message.role == MessageRole.system)
        .map((message) => message.content.trim())
        .where((content) => content.isNotEmpty)
        .toList();
    final payload = <String, dynamic>{
      'model': model,
      'messages': _buildToolMessages(messages),
      'max_tokens': maxTokens,
      'temperature': temperature,
      'stream': stream,
    };
    if (systemPrompts.isNotEmpty)
      payload['system'] = systemPrompts.join('\n\n');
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

  List<Map<String, dynamic>> _buildToolMessages(List<ChatMessage> messages) {
    final result = <Map<String, dynamic>>[];
    final pendingToolResults = <Map<String, dynamic>>[];

    void flushToolResults() {
      if (pendingToolResults.isEmpty) return;
      result.add({
        'role': MessageRole.user,
        'content': List<Map<String, dynamic>>.from(pendingToolResults),
      });
      pendingToolResults.clear();
    }

    for (final message in messages) {
      if (message.role == MessageRole.system) continue;
      if (message.role == MessageRole.tool) {
        if (message.toolCallId == null || message.toolCallId!.trim().isEmpty) {
          throw const MalformedProviderResponseFailure(
            'A tool result message is missing toolCallId.',
          );
        }
        pendingToolResults.add({
          'type': 'tool_result',
          'tool_use_id': message.toolCallId,
          'content': message.content,
          if (message.toolResultIsError) 'is_error': true,
        });
        continue;
      }
      flushToolResults();
      if (message.role == MessageRole.assistant) {
        final blocks = <Map<String, dynamic>>[];
        if (message.content.isNotEmpty)
          blocks.add({'type': 'text', 'text': message.content});
        for (final call in message.toolCalls) {
          blocks.add({
            'type': 'tool_use',
            'id': call.id,
            'name': call.name,
            'input': call.arguments,
          });
        }
        if (blocks.isNotEmpty)
          result.add({'role': MessageRole.assistant, 'content': blocks});
      } else {
        result.add({'role': MessageRole.user, 'content': message.content});
      }
    }
    flushToolResults();
    return result;
  }

  @override
  ToolTurn parseToolTurn(dynamic data) {
    if (data is! Map || data['content'] is! List) {
      throw const MalformedProviderResponseFailure(
        'Anthropic tool response is missing content blocks.',
      );
    }
    final text = StringBuffer();
    final calls = <ToolCall>[];
    for (final block in data['content'] as List) {
      if (block is! Map || block['type'] is! String) {
        throw const MalformedProviderResponseFailure(
          'Anthropic returned a malformed content block.',
        );
      }
      if (block['type'] == 'text') {
        if (block['text'] is! String)
          throw const MalformedProviderResponseFailure(
            'Anthropic text block is malformed.',
          );
        text.write(block['text'] as String);
      } else if (block['type'] == 'tool_use') {
        if (block['id'] is! String ||
            block['name'] is! String ||
            block['input'] is! Map) {
          throw const MalformedProviderResponseFailure(
            'Anthropic tool-use block is malformed.',
          );
        }
        calls.add(
          ToolCall(
            id: block['id'] as String,
            name: block['name'] as String,
            arguments: Map<String, dynamic>.from(block['input'] as Map),
          ),
        );
      }
    }
    final usage = data['usage'];
    return ToolTurn(
      text: text.toString(),
      toolCalls: calls,
      stopReason: data['stop_reason'] is String
          ? data['stop_reason'] as String
          : null,
      inputTokens: usage is Map && usage['input_tokens'] is num
          ? (usage['input_tokens'] as num).toInt()
          : null,
      outputTokens: usage is Map && usage['output_tokens'] is num
          ? (usage['output_tokens'] as num).toInt()
          : null,
    );
  }

  @override
  String getChatEndpoint(String model) => '/messages';
}
