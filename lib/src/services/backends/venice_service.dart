import 'package:dio/dio.dart';

import '../base_ai_service.dart';
import '../../models/chat_message.dart';
import '../../constants/api_config.dart';
import '../../models/model_price.dart';
import '../shared/backend_config.dart';
import '../shared/request_builder.dart';
import '../shared/thinking_fields.dart';
import '../tool_capabilities.dart';

class VeniceService extends BaseStreamingAiService {
  @override
  ToolCapabilities get toolCapabilities =>
      ToolCapabilities.openAiCompatibleStreaming;
  VeniceService({String? baseUrl, required String apiKey})
    : super(
        Dio(
          BaseOptions(
            baseUrl:
                baseUrl ?? BackendConfig.forBackend(ApiBackend.venice).baseUrl,
            headers: {
              'Content-Type': 'application/json',
              ...BackendConfig.forBackend(
                ApiBackend.venice,
              ).authStrategy.getHeaders(apiKey),
            },
          ),
        ),
      );

  @override
  Future<void> readModelPrices(List<dynamic> models) =>
      ModelPrices.readList(ApiBackend.venice, models, ModelPrice.fromVenice);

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
      extraParams: ThinkingFields.switched(sampling.thinking),
    );
  }
}
