import 'package:dio/dio.dart';
import '../base_ai_service.dart';
import '../../models/chat_message.dart';
import '../../constants/api_config.dart';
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
    // Anthropic has a different message format
    final anthropicMessages = messages.map((msg) {
      switch (msg.role) {
        case 'system':
          return {'role': 'system', 'content': msg.content};
        case 'user':
          return {'role': 'user', 'content': msg.content};
        case 'assistant':
          return {'role': 'assistant', 'content': msg.content};
        default:
          return {'role': 'user', 'content': msg.content};
      }
    }).toList();

    return {
      'model': model,
      'messages': anthropicMessages,
      'max_tokens': maxTokens,
      'temperature': temperature,
      'stream': stream,
    };
  }

  @override
  String getChatEndpoint(String model) => '/messages';
}
