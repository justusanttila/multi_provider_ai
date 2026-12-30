import 'package:dio/dio.dart';

import '../base_ai_service.dart';
import '../../models/chat_message.dart';
import '../../constants/api_config.dart';
import '../shared/backend_config.dart';
import '../shared/request_builder.dart';
import '../shared/thinking_fields.dart';
import '../tool_capabilities.dart';

class MistralService extends BaseStreamingAiService {
  @override
  ToolCapabilities get toolCapabilities =>
      ToolCapabilities.openAiCompatibleStreaming;
  MistralService({String? baseUrl, required String apiKey})
    : super(
        Dio(
          BaseOptions(
            baseUrl:
                baseUrl ?? BackendConfig.forBackend(ApiBackend.mistral).baseUrl,
            headers: {
              'Content-Type': 'application/json',
              ...BackendConfig.forBackend(
                ApiBackend.mistral,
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
    return RequestBuilder.buildChatPayload(
      messages: messages,
      model: model,
      temperature: temperature,
      maxTokens: maxTokens,
      stream: stream,
      sampling: sampling,
      extraParams: ThinkingFields.openAi(sampling.thinking),
    );
  }
}
