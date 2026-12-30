import 'package:dio/dio.dart';

import '../base_ai_service.dart';
import '../../models/chat_message.dart';
import '../../constants/api_config.dart';
import '../shared/backend_config.dart';
import '../shared/request_builder.dart';
import '../shared/thinking_fields.dart';
import '../tool_capabilities.dart';

class OpenAIService extends BaseStreamingAiService {
  OpenAIService({String? baseUrl, required String apiKey})
    : super(
        Dio(
          BaseOptions(
            baseUrl:
                baseUrl ?? BackendConfig.forBackend(ApiBackend.openai).baseUrl,
            headers: {
              'Content-Type': 'application/json',
              ...BackendConfig.forBackend(
                ApiBackend.openai,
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
      // The reasoning models (o-series, GPT-5 on) refuse `max_tokens` and
      // any temperature but their own; every current model takes this.
      sendTemperature: false,
      maxTokensField: 'max_completion_tokens',
      extraParams: ThinkingFields.openAi(sampling.thinking),
    );
  }

  @override
  ToolCapabilities get toolCapabilities =>
      ToolCapabilities.openAiCompatibleStreaming;
}
