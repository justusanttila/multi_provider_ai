import 'package:dio/dio.dart';
import '../base_ai_service.dart';
import '../../models/chat_message.dart';
import '../../constants/api_config.dart';
import '../shared/backend_config.dart';
import '../shared/request_builder.dart';

class OpenRouterService extends BaseStreamingAiService {
  OpenRouterService({
    String? baseUrl,
    required String apiKey,
    String? appName,
    String? siteUrl,
  })
    : super(
        Dio(
          BaseOptions(
            baseUrl: baseUrl ?? BackendConfig.forBackend(ApiBackend.openrouter).baseUrl,
            headers: {
              'Content-Type': 'application/json',
              'HTTP-Referer':
                  (siteUrl != null && siteUrl.trim().isNotEmpty)
                      ? siteUrl.trim()
                      : ApiConfig.openrouterDefaultSiteUrl,
              'X-Title':
                  (appName != null && appName.trim().isNotEmpty)
                      ? appName.trim()
                      : ApiConfig.openrouterDefaultAppName,
              ...BackendConfig.forBackend(ApiBackend.openrouter).authStrategy.getHeaders(apiKey),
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
}
