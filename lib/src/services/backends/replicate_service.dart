import 'dart:async';
import 'dart:convert';
import 'package:dio/dio.dart';
import '../base_ai_service.dart';
import '../../models/ai_context_result.dart';
import '../../models/chat_message.dart';
import '../../constants/api_config.dart';
import '../shared/backend_config.dart';
import '../streaming_chunk.dart';
import '../../utils/token_history_service.dart';
import '../../utils/token_service.dart';

class ReplicateService extends BaseStreamingAiService {
  ReplicateService({String? baseUrl, required String apiKey})
    : super(
        Dio(
          BaseOptions(
            baseUrl:
                baseUrl ??
                BackendConfig.forBackend(ApiBackend.replicate).baseUrl,
            headers: {
              'Content-Type': 'application/json',
              'Authorization': 'Bearer $apiKey',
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
    // Replicate has a different format
    return {
      'version': model,
      'input': {
        'messages': messages
            .map((m) => {'role': m.role, 'content': m.content})
            .toList(),
        'temperature': temperature,
        'max_tokens': maxTokens,
      },
      if (stream) 'stream': true,
    };
  }

  String? _extractUrl(Map<String, dynamic> data, String key) {
    final urls = data['urls'];
    if (urls is Map) {
      final value = urls[key]?.toString();
      if (value != null && value.isNotEmpty) {
        return value;
      }
    }
    return null;
  }

  Future<Map<String, dynamic>> _createPrediction(
    List<ChatMessage> messages, {
    required String model,
    required double temperature,
    required int maxTokens,
    required bool stream,
    CancelToken? cancelToken,
  }) async {
    final response = await retryWithBackoff(
      () => dio.post(
        getChatEndpoint(model),
        data: buildRequestPayload(
          messages: messages,
          model: model,
          temperature: temperature,
          maxTokens: maxTokens,
          stream: stream,
        ),
        cancelToken: cancelToken,
      ),
    );

    return Map<String, dynamic>.from(response.data as Map);
  }

  @override
  String getChatEndpoint(String model) => '/predictions';

  String _predictionOutputToText(dynamic output) {
    if (output == null) {
      return '';
    }

    if (output is String) {
      return output;
    }

    if (output is List) {
      return output.map((item) => item?.toString() ?? '').join();
    }

    return output.toString();
  }

  Future<Map<String, dynamic>> _pollPrediction(
    String predictionUrl, {
    CancelToken? cancelToken,
  }) async {
    const maxAttempts = 120;

    for (var i = 0; i < maxAttempts; i++) {
      if (cancelToken?.isCancelled ?? false) {
        throw DioException(
          requestOptions: RequestOptions(path: predictionUrl),
          type: DioExceptionType.cancel,
          error: 'Request cancelled',
        );
      }

      final resultResponse = await dio.get(
        predictionUrl,
        cancelToken: cancelToken,
      );
      final data = Map<String, dynamic>.from(resultResponse.data as Map);
      final status = (data['status'] ?? '').toString().toLowerCase();

      if (status == 'succeeded') {
        return data;
      }

      if (status == 'failed' || status == 'canceled' || status == 'cancelled') {
        final error = data['error']?.toString() ?? 'Unknown prediction failure';
        throw Exception('Replicate prediction $status: $error');
      }

      await Future<void>.delayed(const Duration(seconds: 1));
    }

    throw TimeoutException('Replicate prediction timed out');
  }

  Future<String> _runPrediction(
    List<ChatMessage> messages, {
    required String model,
    required double temperature,
    required int maxTokens,
    CancelToken? cancelToken,
  }) async {
    final prediction = await _createPrediction(
      messages,
      model: model,
      temperature: temperature,
      maxTokens: maxTokens,
      stream: false,
      cancelToken: cancelToken,
    );

    var predictionUrl = _extractUrl(prediction, 'get');
    if ((predictionUrl == null || predictionUrl.isEmpty) &&
        prediction['id'] != null) {
      predictionUrl = '/predictions/${prediction['id']}';
    }

    if (predictionUrl == null || predictionUrl.isEmpty) {
      throw Exception('Replicate response missing prediction URL');
    }

    final completedPrediction = await _pollPrediction(
      predictionUrl,
      cancelToken: cancelToken,
    );
    return _predictionOutputToText(completedPrediction['output']);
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
    final output = await _runPrediction(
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

  /// The server-sent events in [lines] as (type, data). The model's text is
  /// the data itself, so only the one space after the colon is dropped, and
  /// a line break in it comes as another `data` line.
  static Stream<(String, String)> _events(Stream<String> lines) async* {
    var type = '';
    final data = <String>[];
    await for (final line in lines) {
      if (line.isEmpty) {
        if (data.isNotEmpty) yield (type, data.join('\n'));
        type = '';
        data.clear();
      } else if (line.startsWith('event:')) {
        type = line.substring(6).trim();
      } else if (line.startsWith('data:')) {
        final value = line.substring(5);
        data.add(value.startsWith(' ') ? value.substring(1) : value);
      }
    }
    if (data.isNotEmpty) yield (type, data.join('\n'));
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
      final prediction = await _createPrediction(
        messages,
        model: model,
        temperature: temperature,
        maxTokens: maxTokens,
        stream: true,
        cancelToken: cancelToken,
      );

      final streamUrl = _extractUrl(prediction, 'stream');
      var predictionUrl = _extractUrl(prediction, 'get');
      if ((predictionUrl == null || predictionUrl.isEmpty) &&
          prediction['id'] != null) {
        predictionUrl = '/predictions/${prediction['id']}';
      }

      if (streamUrl != null && streamUrl.isNotEmpty) {
        final response = await retryWithBackoff(
          () => dio.get(
            streamUrl,
            options: Options(
              responseType: ResponseType.stream,
              headers: {'Accept': 'text/event-stream'},
            ),
            cancelToken: cancelToken,
          ),
        );

        final stream = response.data.stream as Stream<List<int>>;
        final lineStream = stream
            .cast<List<int>>()
            .transform(const Utf8Decoder(allowMalformed: true))
            .transform(const LineSplitter());

        await for (final (event, data) in _events(lineStream)) {
          if (event == 'output' && data.isNotEmpty) {
            outputBuffer.write(data);
            yield StreamingChunk.text(data);
          } else if (event == 'error') {
            throw Exception('Replicate stream error: $data');
          } else if (event == 'done') {
            try {
              final parsed = jsonDecode(data);
              if (parsed is Map<String, dynamic>) {
                final reason = parsed['reason']?.toString().toLowerCase();
                if (reason == 'canceled' || reason == 'cancelled') {
                  wasCancelled = true;
                }
              }
            } catch (_) {
              // Some providers return non-JSON done payloads. Ignore parse failures.
            }
            break;
          }
        }

        // If stream had no output chunks, poll once for final state/output.
        if (!wasCancelled &&
            outputBuffer.isEmpty &&
            predictionUrl != null &&
            predictionUrl.isNotEmpty) {
          final completed = await _pollPrediction(
            predictionUrl,
            cancelToken: cancelToken,
          );
          final output = _predictionOutputToText(completed['output']);
          if (output.isNotEmpty) {
            outputBuffer.write(output);
            yield StreamingChunk.text(output);
          }
        }
      } else {
        if (predictionUrl == null || predictionUrl.isEmpty) {
          throw Exception('Replicate response missing prediction URL');
        }

        final completed = await _pollPrediction(
          predictionUrl,
          cancelToken: cancelToken,
        );
        final output = _predictionOutputToText(completed['output']);
        if (output.isNotEmpty) {
          outputBuffer.write(output);
          yield StreamingChunk.text(output);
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
    final response = await retryWithBackoff(() => dio.get('/models'));
    final results = response.data['results'];

    if (results is List) {
      final models = results
          .whereType<Map>()
          .map((item) => Map<String, dynamic>.from(item))
          .map((item) {
            final owner = item['owner']?.toString() ?? '';
            final name = item['name']?.toString() ?? '';
            if (owner.isNotEmpty && name.isNotEmpty) {
              return '$owner/$name';
            }
            return '';
          })
          .where((item) => item.isNotEmpty)
          .toSet()
          .toList();

      if (models.isNotEmpty) {
        return models;
      }
    }

    throw StateError('Replicate returned no models.');
  }
}
