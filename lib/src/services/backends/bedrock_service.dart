import 'package:dio/dio.dart';
import '../base_ai_service.dart';
import '../../models/ai_context_result.dart';
import '../../models/chat_message.dart';
import '../../constants/api_config.dart';
import '../shared/backend_config.dart';
import '../streaming_chunk.dart';
import '../../utils/token_history_service.dart';
import '../../utils/token_service.dart';

class BedrockService extends BaseStreamingAiService {
  BedrockService({String? baseUrl, required String apiKey})
    : super(
        Dio(
          BaseOptions(
            baseUrl: baseUrl ?? BackendConfig.forBackend(ApiBackend.bedrock).baseUrl,
            headers: {
              'Content-Type': 'application/json',
              // Bedrock bearer API keys are supported for Bedrock and
              // Bedrock Runtime APIs.
              // For IAM credential-based access, request signing (SigV4)
              // is still required and is not implemented in this client.
              'Authorization': 'Bearer $apiKey',
            },
          ),
        ),
      );

  String _controlPlaneBaseUrl() {
    final baseUrl = dio.options.baseUrl;
    final uri = Uri.tryParse(baseUrl);
    if (uri == null || uri.host.isEmpty) {
      return baseUrl;
    }

    // Runtime calls use bedrock-runtime.* while model listing is a control-plane
    // API served from bedrock.*.
    if (!uri.host.contains('bedrock-runtime')) {
      return baseUrl;
    }

    final controlHost = uri.host.replaceFirst('bedrock-runtime', 'bedrock');
    return uri.replace(host: controlHost).toString();
  }

  @override
  Map<String, dynamic> buildRequestPayload({
    required List<ChatMessage> messages,
    required String model,
    required double temperature,
    required int maxTokens,
    required bool stream,
  }) {
    // Bedrock converse-style payload. Some proxy gateways also accept this.
    return {
      'messages': messages
          .map(
            (m) => {
              'role': m.role,
              'content': [
                {'text': m.content},
              ],
            },
          )
          .toList(),
      'inferenceConfig': {
        'maxTokens': maxTokens,
        'temperature': temperature,
      },
    };
  }

  @override
  String getChatEndpoint(String model) => '/model/$model/converse';

  String _extractText(dynamic data) {
    if (data is! Map) {
      return data?.toString() ?? '';
    }

    final map = Map<String, dynamic>.from(data);

    final output = map['output'];
    if (output is Map<String, dynamic>) {
      final message = output['message'];
      if (message is Map<String, dynamic>) {
        final content = message['content'];
        if (content is List) {
          final buffer = StringBuffer();
          for (final entry in content) {
            if (entry is Map<String, dynamic>) {
              final text = entry['text'];
              if (text is String && text.isNotEmpty) {
                buffer.write(text);
              }
            }
          }
          final built = buffer.toString();
          if (built.isNotEmpty) {
            return built;
          }
        }
      }
    }

    final outputs = map['outputs'];
    if (outputs is List && outputs.isNotEmpty) {
      final first = outputs.first;
      if (first is Map<String, dynamic>) {
        final text = first['text'];
        if (text is String) {
          return text;
        }
      }
    }

    final completion = map['completion'];
    if (completion is String) {
      return completion;
    }

    final body = map['body'];
    if (body is String && body.isNotEmpty) {
      return body;
    }

    return '';
  }

  Future<String> _requestCompletion(
    List<ChatMessage> messages, {
    required String model,
    required double temperature,
    required int maxTokens,
    CancelToken? cancelToken,
  }) async {
    try {
      final response = await retryWithBackoff(
        () => dio.post(
          '/model/$model/converse',
          data: buildRequestPayload(
            messages: messages,
            model: model,
            temperature: temperature,
            maxTokens: maxTokens,
            stream: false,
          ),
          cancelToken: cancelToken,
        ),
      );
      return _extractText(response.data);
    } catch (e) {
      if (e is DioException &&
          e.response != null &&
          (e.response!.statusCode == 404 || e.response!.statusCode == 400)) {
        final fallback = await retryWithBackoff(
          () => dio.post(
            '/model/$model/invoke',
            data: {
              'messages': messages
                  .map((m) => {'role': m.role, 'content': m.content})
                  .toList(),
              'max_tokens': maxTokens,
              'temperature': temperature,
            },
            cancelToken: cancelToken,
          ),
        );
        return _extractText(fallback.data);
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
    final messages = switch (context) {
      MessagesContext(:final messages) => messages,
    };
    final inTokens = countContextTokens(context);
    final output = await _requestCompletion(
      messages,
      model: model,
      temperature: 0.6,
      maxTokens: 4096,
      cancelToken: cancelToken,
    );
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
    final messages = switch (context) {
      MessagesContext(:final messages) => messages,
    };

    final inTokens = countContextTokens(context);
    final outputBuffer = StringBuffer();
    var wasCancelled = false;
    var finalCompletionTokens = 0;

    try {
      final output = await _requestCompletion(
        messages,
        model: model,
        temperature: temperature,
        maxTokens: maxTokens,
        cancelToken: cancelToken,
      );
      if (output.isNotEmpty) {
        outputBuffer.write(output);
        yield StreamingChunk.text(output);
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

      final outTokens = TokenService.countTokens(outputBuffer.toString());
      finalCompletionTokens = outTokens.tokens;
      await TokenHistoryService.addCall(inTokens, outTokens, type);
    }

    if (!wasCancelled) {
      yield StreamingChunk.usage(
        promptTokens: inTokens.tokens,
        completionTokens: finalCompletionTokens,
      );
    }
  }

  @override
  Future<List<String>> fetchModels() async {
    try {
      final controlDio = Dio(
        BaseOptions(
          baseUrl: _controlPlaneBaseUrl(),
          headers: Map<String, dynamic>.from(dio.options.headers),
          connectTimeout: dio.options.connectTimeout,
          receiveTimeout: dio.options.receiveTimeout,
        ),
      );

      final response = await retryWithBackoff(
        () => controlDio.get('/foundation-models'),
      );
      final summaries = response.data['modelSummaries'];
      if (summaries is List) {
        final models = summaries
            .whereType<Map>()
            .map((item) => Map<String, dynamic>.from(item))
            .map((item) => item['modelId']?.toString() ?? '')
            .where((id) => id.isNotEmpty)
            .toSet()
            .toList();
        if (models.isNotEmpty) {
          return models;
        }
      }

      throw StateError('Bedrock returned no foundation models.');
    } on DioException catch (e) {
      final status = e.response?.statusCode;
      final statusSuffix = status != null ? ' (HTTP $status)' : '';
      throw Exception(
        'Failed to fetch Bedrock models$statusSuffix: ${e.message ?? 'Unknown error'}',
      );
    } catch (e) {
      if (e is StateError) {
        rethrow;
      }
      throw Exception('Failed to fetch Bedrock models: $e');
    }
  }
}
