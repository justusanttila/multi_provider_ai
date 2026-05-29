import 'dart:convert';
import 'package:dio/dio.dart';
import 'package:json_repair_flutter/json_repair_flutter.dart';
import '../base_ai_service.dart';
import '../../models/ai_context_result.dart';
import '../../models/chat_message.dart';
import '../../constants/api_config.dart';
import '../../constants/message_roles.dart';
import '../shared/backend_config.dart';
import '../streaming_chunk.dart';
import '../../utils/token_history_service.dart';
import '../../utils/token_service.dart';
import '../../utils/logger.dart';

class GoogleService extends BaseStreamingAiService {
  final String apiKey;

  GoogleService({String? baseUrl, required String? apiKey})
    : apiKey = apiKey?.trim() ?? '',
      super(
        Dio(
          BaseOptions(
            baseUrl: baseUrl ?? BackendConfig.forBackend(ApiBackend.google).baseUrl,
            headers: {
              'Content-Type': 'application/json',
            },
          ),
        ),
      );

  String _normalizedModel(String model) {
    final trimmed = model.trim();
    if (trimmed.startsWith('models/')) {
      return trimmed;
    }
    return 'models/$trimmed';
  }

  String _endpointForModel(String model, {required bool stream}) {
    final action = stream ? 'streamGenerateContent' : 'generateContent';
    return '/${_normalizedModel(model)}:$action';
  }

  String _extractCandidateText(dynamic data) {
    if (data is! Map<String, dynamic>) {
      return '';
    }

    final candidates = data['candidates'];
    if (candidates is! List || candidates.isEmpty) {
      return '';
    }

    final first = candidates.first;
    if (first is! Map<String, dynamic>) {
      return '';
    }

    final content = first['content'];
    if (content is! Map<String, dynamic>) {
      final text = first['text'];
      return text is String ? text : '';
    }

    final parts = content['parts'];
    if (parts is! List) {
      return '';
    }

    final buffer = StringBuffer();
    for (final part in parts) {
      if (part is Map<String, dynamic>) {
        final text = part['text'];
        if (text is String && text.isNotEmpty) {
          buffer.write(text);
        }
      }
    }

    return buffer.toString();
  }

  @override
  Map<String, dynamic> buildRequestPayload({
    required List<ChatMessage> messages,
    required String model,
    required double temperature,
    required int maxTokens,
    required bool stream,
  }) {
    final systemPrompts = <String>[];
    final contents = <Map<String, dynamic>>[];

    for (final msg in messages) {
      if (msg.role == MessageRole.system) {
        final text = msg.content.trim();
        if (text.isNotEmpty) {
          systemPrompts.add(text);
        }
        continue;
      }

      final role = msg.role == MessageRole.assistant ? 'model' : 'user';
      contents.add({
        'role': role,
        'parts': [
          {'text': msg.content},
        ],
      });
    }

    if (contents.isEmpty) {
      contents.add({
        'role': 'user',
        'parts': [
          {'text': ''},
        ],
      });
    }

    final payload = <String, dynamic>{
      'contents': contents,
      'generationConfig': {
        'temperature': temperature,
        'maxOutputTokens': maxTokens,
      },
    };

    if (systemPrompts.isNotEmpty) {
      payload['systemInstruction'] = {
        'parts': [
          {'text': systemPrompts.join('\n\n')},
        ],
      };
    }

    return payload;
  }

  @override
  String getChatEndpoint(String model) => _endpointForModel(model, stream: false);

  @override
  Future<String> generateText(
    AIContextResult context, {
    required String model,
    CancelToken? cancelToken,
    String type = 'unknown',
  }) async {
    final messages = switch (context) {
      MessagesContext(:final messages) => messages,
    };

    final inTokens = countContextTokens(context);
    final endpoint = _endpointForModel(model, stream: false);

    final response = await retryWithBackoff(
      () => dio.post(
        endpoint,
        queryParameters: {'key': apiKey},
        data: buildRequestPayload(
          messages: messages,
          model: model,
          temperature: 0.6,
          maxTokens: 4096,
          stream: false,
        ),
        cancelToken: cancelToken,
      ),
    );

    final output = _extractCandidateText(response.data);
    final outTokens = countTokens(output);
    await TokenHistoryService.addCall(inTokens, outTokens, type);
    return output;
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
    resetStreamingState();
    final messages = switch (context) {
      MessagesContext(:final messages) => messages,
    };
    final inTokens = countContextTokens(context);
    final outputBuffer = StringBuffer();
    int? apiCompletionTokens;
    var usageChunkEmitted = false;
    var wasCancelled = false;
    var finalCompletionTokens = 0;

    try {
      final endpoint = _endpointForModel(model, stream: true);
      final response = await retryWithBackoff(
        () => dio.post(
          endpoint,
          queryParameters: {
            'key': apiKey,
            'alt': 'sse',
          },
          data: buildRequestPayload(
            messages: messages,
            model: model,
            temperature: temperature,
            maxTokens: maxTokens,
            stream: true,
          ),
          options: Options(
            responseType: ResponseType.stream,
            headers: {'Accept': 'text/event-stream'},
          ),
          cancelToken: cancelToken,
        ),
      );

      final stream = response.data.stream as Stream<List<int>>;
      final lineStream = stream
          .map((list) => utf8.decode(list, allowMalformed: true))
          .transform(const LineSplitter());

      await for (final line in lineStream) {
        if (line.trim().isEmpty || !line.startsWith('data:')) {
          continue;
        }

        final raw = line.substring(5).trim();
        if (raw.isEmpty || raw == '[DONE]') {
          continue;
        }

        try {
          final parsed = repairJson(raw);

          final usage = parsed['usageMetadata'];
          if (usage is Map<String, dynamic>) {
            final promptTokens = usage['promptTokenCount'] as int?;
            final completionTokens = usage['candidatesTokenCount'] as int?;
            if (completionTokens != null) {
              apiCompletionTokens = completionTokens;
            }
            if (promptTokens != null || completionTokens != null) {
              usageChunkEmitted = true;
              yield StreamingChunk.usage(
                promptTokens: promptTokens,
                completionTokens: completionTokens,
              );
            }
          }

          final text = _extractCandidateText(parsed);
          if (text.isNotEmpty) {
            outputBuffer.write(text);
            yield StreamingChunk.text(text);
          }
        } catch (e) {
          AppLogger.debug('Skipping malformed Google SSE chunk: $e');
          continue;
        }
      }
    } catch (e) {
      if (e is DioException && e.type == DioExceptionType.cancel) {
        wasCancelled = true;
      }
      if (!wasCancelled) {
        rethrow;
      }
    } finally {
      if (cancelToken?.isCancelled ?? false) {
        wasCancelled = true;
      }

      TokenCount outTokens;
      String tokenSource = 'tiktoken';
      int? cachedTokens;

      if (apiCompletionTokens != null) {
        outTokens = createActualTokenCount(apiCompletionTokens);
        tokenSource = 'api';
        cachedTokens = apiCompletionTokens;
      } else {
        outTokens = countTokens(outputBuffer.toString());
      }

      finalCompletionTokens = outTokens.tokens;

      await TokenHistoryService.addCall(
        inTokens,
        outTokens,
        type,
        tokenSource: tokenSource,
        cachedTokens: cachedTokens,
      );
    }

    if (!wasCancelled && !usageChunkEmitted) {
      yield StreamingChunk.usage(
        promptTokens: inTokens.tokens,
        completionTokens: finalCompletionTokens,
      );
    }
  }

  @override
  Future<List<String>> fetchModels() async {
    if (apiKey.isEmpty) {
      throw StateError('Google API key is required to fetch models.');
    }

    try {
      final response = await retryWithBackoff(
        () => dio.get(
          '/models',
          queryParameters: {'key': apiKey},
        ),
      );

      final modelsNode = response.data['models'];
      if (modelsNode is List) {
        final models = modelsNode
            .whereType<Map>()
            .map((item) => Map<String, dynamic>.from(item))
            .map((item) => (item['name'] ?? '').toString())
            .map((name) => name.startsWith('models/') ? name.substring(7) : name)
            .where((name) => name.startsWith('gemini-'))
            .toSet()
            .toList()
          ..sort();

        if (models.isNotEmpty) {
          return models;
        }
      }

      throw StateError('Google returned no Gemini models.');
    } on DioException catch (e) {
      final status = e.response?.statusCode;
      final statusSuffix = status != null ? ' (HTTP $status)' : '';
      throw Exception(
        'Failed to fetch Google models$statusSuffix: ${e.message ?? 'Unknown error'}',
      );
    } catch (e) {
      if (e is StateError) {
        rethrow;
      }
      throw Exception('Failed to fetch Google models: $e');
    }
  }
}
