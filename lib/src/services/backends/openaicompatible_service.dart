import 'dart:async';
import 'dart:convert';
import 'package:dio/dio.dart';
import 'package:json_repair_flutter/json_repair_flutter.dart';
import '../base_ai_service.dart';
import '../streaming_chunk.dart';
import '../../models/ai_context_result.dart';
import '../../models/chat_message.dart';
import '../../constants/api_config.dart';
import '../../utils/error_messages.dart';
import '../../utils/logger.dart';
import '../shared/backend_config.dart';
import '../shared/request_builder.dart';
import '../thinking_token_parser.dart';

class OpenaiCompatibleService extends BaseStreamingAiService {
  final String? apiKey;

  OpenaiCompatibleService({String? baseUrl, required this.apiKey})
    : super(
        Dio(
          BaseOptions(
            baseUrl: baseUrl ?? BackendConfig.forBackend(ApiBackend.openaicompatible).baseUrl,
            headers: {
              'Content-Type': 'application/json',
              ...BackendConfig.forBackend(ApiBackend.openaicompatible).authStrategy.getHeaders(apiKey),
            },
            connectTimeout: const Duration(seconds: 10),
            receiveTimeout: const Duration(seconds: 30),
          ),
        ),
        thinkingConfig: ThinkingTokenConfig.none, // Auto-detect thinking format at runtime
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
  Future<List<String>> fetchModels() async {
    // Use shorter timeouts for model fetching to fail faster
    final quickDio = Dio(
      BaseOptions(
        baseUrl: dio.options.baseUrl,
        headers: dio.options.headers,
        connectTimeout: const Duration(seconds: 3),
        receiveTimeout: const Duration(seconds: 5),
      ),
    );

    try {
      final response = await quickDio.get(modelsEndpoint);
      if (response.statusCode == 200) {
        final data = response.data['data'] as List;
        final models = data.map((m) => m['id'] as String).toList();
        return models;
      }
      throw Exception(ErrorMessages.modelsFetchFailed);
    } catch (e) {
      if (e is DioException && e.type == DioExceptionType.connectionError) {
        throw Exception('Cannot reach OpenAI Compatible backend at ${dio.options.baseUrl}. Please check the URL and ensure the server is running.');
      }
      rethrow;
    }
  }

  @override
  Future<String> generateText(
    AIContextResult context, {
    required String model,
    CancelToken? cancelToken,
    String type = 'unknown',
  }) async {
    return await super.generateText(context, model: model, cancelToken: cancelToken, type: type);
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

  @override
  Stream<StreamingChunk> parseSSEStream(
    Response response,
    StringBuffer outputBuffer, {
    Function(int?, int?)? onUsageReceived,
  }) async* {
    final stream = response.data.stream as Stream<List<int>>;
    final stringStream = stream.map(
      (list) => utf8.decode(list, allowMalformed: true),
    );

    try {
      await for (final chunk in stringStream.transform(const LineSplitter())) {
        // Skip empty chunks
        if (chunk.trim().isEmpty) continue;

        // Handle SSE data lines
        if (chunk.startsWith('data: ')) {
          final data = chunk.substring(6).trim();

          // Check for stream completion
          if (data == '[DONE]') {
            AppLogger.debug('SSE stream completed successfully');
            yield* flushPendingThinkingProbe(outputBuffer);
            yield* flushPendingParserBuffer(outputBuffer);
            break;
          }

          // Skip keep-alive or empty data
          if (data.isEmpty || data == '{}') continue;

          try {
            final json = repairJson(data);
            final delta = json['choices']?[0]?['delta'];

            // Some servers (e.g. llama.cpp with Gemma4 thinking via chat/completions)
            // expose reasoning/thinking in a separate delta field rather than inline
            // in delta.content.  Check these fields first and emit as thinking chunks
            // directly, bypassing the tag-based parser.
            final reasoningContent =
                delta?['reasoning_content'] as String? ??
                delta?['reasoning'] as String? ??
                delta?['thinking'] as String?;
            if (reasoningContent != null && reasoningContent.isNotEmpty) {
              yield StreamingChunk.thinking(reasoningContent);
            }

            // For chat completions (/chat/completions): delta.content
            // For text completions (/completions): choices[0].text
            var content = _extractContentText(delta?['content']);
            if (content.isEmpty) {
              content = json['choices']?[0]?['text'] as String? ?? '';
            }

            if (content.isNotEmpty) {
              // Check for thinking tokens in the content
              yield* parseThinkingTokens(content, outputBuffer);
            }
          } catch (e) {
            // Log malformed JSON but don't fail the stream
            AppLogger.warning('Malformed SSE JSON chunk: $data', e);
            continue;
          }
        }
        // Handle SSE event types if needed
        else if (chunk.startsWith('event: ')) {
          final eventType = chunk.substring(7).trim();
          AppLogger.debug('SSE event: $eventType');
        }
        // Handle potential errors from server
        else if (chunk.startsWith('error: ')) {
          final errorMsg = chunk.substring(7).trim();
          AppLogger.error('SSE stream error: $errorMsg');
          throw Exception('Stream error: $errorMsg');
        }
      }

      // Flush any buffered probe text when the stream ends naturally without
      // an explicit [DONE] marker.
      yield* flushPendingThinkingProbe(outputBuffer);
      yield* flushPendingParserBuffer(outputBuffer);
    } on DioException catch (e) {
      if (e.type == DioExceptionType.cancel || CancelToken.isCancel(e)) {
        AppLogger.debug('SSE stream cancelled by user');
        resetStreamingState();
        return;
      }
      rethrow;
    } catch (e) {
      final message = e.toString().toLowerCase();
      if (message.contains('request cancelled') ||
          message.contains('request canceled') ||
          message.contains('manually cancelled') ||
          message.contains('manually canceled')) {
        AppLogger.debug('SSE stream cancelled by user');
        resetStreamingState();
        return;
      }
      rethrow;
    }
  }

  /// Extract content text from various OpenAI delta formats
  String _extractContentText(dynamic content) {
    if (content == null) return '';

    if (content is String) {
      return content;
    }

    if (content is List) {
      // Handle array-of-parts format (some OpenAI-compatible APIs)
      final buffer = StringBuffer();
      for (final part in content) {
        if (part is Map<String, dynamic> && part['type'] == 'text') {
          buffer.write(part['text'] ?? '');
        }
      }
      return buffer.toString();
    }

    return '';
  }
}
