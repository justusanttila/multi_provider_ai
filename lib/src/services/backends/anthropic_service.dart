import 'package:dio/dio.dart';
import '../base_ai_service.dart';
import '../../models/chat_message.dart';
import '../../constants/api_config.dart';
import '../../constants/message_roles.dart';
import '../shared/backend_config.dart';

class AnthropicService extends BaseStreamingAiService {
  AnthropicService({String? baseUrl, required String apiKey})
    : super(
        Dio(
          BaseOptions(
            baseUrl: baseUrl ?? BackendConfig.forBackend(ApiBackend.anthropic).baseUrl,
            headers: {
              'Content-Type': 'application/json',
              ...BackendConfig.forBackend(ApiBackend.anthropic).authStrategy.getHeaders(apiKey),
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
  String getChatEndpoint(String model) => '/messages';
}
