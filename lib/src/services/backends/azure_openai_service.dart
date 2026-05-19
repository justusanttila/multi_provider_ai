import 'package:dio/dio.dart';
import '../base_ai_service.dart';
import '../../models/chat_message.dart';
import '../../constants/api_config.dart';
import '../shared/backend_config.dart';
import '../shared/request_builder.dart';

class AzureOpenAIService extends BaseStreamingAiService {
  AzureOpenAIService({String? baseUrl, required String apiKey})
    : super(
        Dio(
          BaseOptions(
            baseUrl: baseUrl ?? BackendConfig.forBackend(ApiBackend.azureOpenai).baseUrl,
            headers: {
              'Content-Type': 'application/json',
              'api-key': apiKey, // Azure uses api-key header instead of Authorization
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
    return RequestBuilder.buildChatPayload(
      messages: messages,
      model: model,
      temperature: temperature,
      maxTokens: maxTokens,
      stream: stream,
    );
  }

  @override
  String getChatEndpoint(String model) => '/chat/completions';
}
