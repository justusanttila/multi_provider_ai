import 'package:dio/dio.dart';

import '../base_ai_service.dart';
import '../../models/chat_message.dart';
import '../../constants/api_config.dart';
import '../../models/model_price.dart';
import '../../utils/error_messages.dart';
import '../shared/backend_config.dart';
import '../shared/request_builder.dart';
import '../shared/thinking_fields.dart';
import '../tool_capabilities.dart';

class OpenRouterService extends BaseStreamingAiService {
  @override
  ToolCapabilities get toolCapabilities =>
      ToolCapabilities.openAiCompatibleStreaming;
  OpenRouterService({
    String? baseUrl,
    required String apiKey,
    String? appName,
    String? siteUrl,
  }) : super(
         Dio(
           BaseOptions(
             baseUrl:
                 baseUrl ??
                 BackendConfig.forBackend(ApiBackend.openrouter).baseUrl,
             headers: {
               'Content-Type': 'application/json',
               'HTTP-Referer': (siteUrl != null && siteUrl.trim().isNotEmpty)
                   ? siteUrl.trim()
                   : ApiConfig.openrouterDefaultSiteUrl,
               'X-Title': (appName != null && appName.trim().isNotEmpty)
                   ? appName.trim()
                   : ApiConfig.openrouterDefaultAppName,
               ...BackendConfig.forBackend(
                 ApiBackend.openrouter,
               ).authStrategy.getHeaders(apiKey),
             },
           ),
         ),
       );

  /// OpenRouter's `/models` endpoint returns a very large payload (hundreds of
  /// models with extensive metadata), which makes fetching noticeably slower
  /// than providers like Grok. Use a dedicated short-timeout request so the
  /// fetch fails fast on connection problems instead of hanging, while still
  /// allowing enough time to download the large model list.
  @override
  Future<List<String>> fetchModels() async {
    final quickDio = Dio(
      BaseOptions(
        baseUrl: dio.options.baseUrl,
        headers: dio.options.headers,
        connectTimeout: const Duration(seconds: 3),
        receiveTimeout: const Duration(seconds: 15),
      ),
    );

    final response = await quickDio.get(modelsEndpoint);
    if (response.statusCode == 200) {
      final data = response.data['data'] as List;
      final models = data.map((m) => m['id'] as String).toList();
      await ModelPrices.readList(
        ApiBackend.openrouter,
        data,
        ModelPrice.fromOpenRouter,
      );
      return models;
    }
    throw Exception(ErrorMessages.modelsFetchFailed);
  }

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
      sampling: sampling,
      extraParams: ThinkingFields.openRouter(sampling.thinking),
    );
  }
}
