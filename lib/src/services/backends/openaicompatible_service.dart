import 'dart:async';

import 'package:dio/dio.dart';

import '../base_ai_service.dart';
import '../streaming_chunk.dart';
import '../../models/ai_context_result.dart';
import '../../models/chat_message.dart';
import '../../constants/api_config.dart';
import '../../utils/error_messages.dart';
import '../shared/backend_config.dart';
import '../shared/request_builder.dart';
import '../shared/thinking_fields.dart';
import '../thinking_token_parser.dart';
import '../tool_capabilities.dart';

class OpenaiCompatibleService extends BaseStreamingAiService {
  @override
  ToolCapabilities get toolCapabilities =>
      ToolCapabilities.openAiCompatibleStreaming;
  final String? apiKey;

  OpenaiCompatibleService({
    String? baseUrl,
    required this.apiKey,
    Duration? receiveTimeout,
  }) : super(
         Dio(
           BaseOptions(
             baseUrl:
                 baseUrl ??
                 BackendConfig.forBackend(ApiBackend.openaicompatible).baseUrl,
             headers: {
               'Content-Type': 'application/json',
               ...BackendConfig.forBackend(
                 ApiBackend.openaicompatible,
               ).authStrategy.getHeaders(apiKey),
             },
             connectTimeout: const Duration(seconds: 10),
             // Local inference often takes longer than hosted APIs. Consumers
             // may lower this, but never inherit the old 30-second ceiling.
             receiveTimeout: receiveTimeout ?? const Duration(minutes: 5),
           ),
         ),
         thinkingConfig:
             ThinkingTokenConfig.none, // Auto-detect thinking format at runtime
       ) {
    // A local server can spend minutes reading a long prompt before the
    // first token, so it gets the whole receive timeout to start.
    streamStartTimeout = receiveTimeout ?? const Duration(minutes: 5);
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
      // llama.cpp and LM Studio read the repetition penalty under this
      // name; vLLM and the hosted servers under the OpenAI-style one.
      extraParams: {
        'repeat_penalty': ?sampling.repetitionPenalty,
        ...ThinkingFields.compatible(sampling.thinking),
      },
    );
  }

  @override
  Future<List<String>> fetchModels() async {
    // Use shorter timeouts for model fetching to fail faster
    final quickDio = Dio(
      BaseOptions(
        baseUrl: dio.options.baseUrl,
        headers: dio.options.headers,
        connectTimeout: const Duration(seconds: 3),
        receiveTimeout: const Duration(seconds: 10),
      ),
    );

    final response = await quickDio.get(modelsEndpoint);
    if (response.statusCode == 200) {
      final data = response.data['data'] as List;
      final models = data.map((m) => m['id'] as String).toList();
      return models;
    }
    throw Exception(ErrorMessages.modelsFetchFailed);
  }

  @override
  Future<String> generateText(
    AIContextResult context, {
    required String model,
    CancelToken? cancelToken,
    String type = 'unknown',
  }) async {
    return await super.generateText(
      context,
      model: model,
      cancelToken: cancelToken,
      type: type,
    );
  }

  @override
  Stream<StreamingChunk> generateTextStream(
    AIContextResult context, {
    required String model,
    double temperature = 0.6,
    int maxTokens = 4096,
    int maxContext = 32768,
    CancelToken? cancelToken,
    String type = 'unknown',
  }) async* {
    yield* super.generateTextStream(
      context,
      model: model,
      temperature: temperature,
      maxTokens: maxTokens,
      maxContext: maxContext,
      cancelToken: cancelToken,
      type: type,
    );
  }
}
