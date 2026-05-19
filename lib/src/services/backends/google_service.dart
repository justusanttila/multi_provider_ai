import 'package:dio/dio.dart';
import '../base_ai_service.dart';
import '../../models/ai_context_result.dart';
import '../../models/chat_message.dart';
import '../../constants/api_config.dart';
import '../../constants/message_roles.dart';
import '../shared/backend_config.dart';
import '../streaming_chunk.dart';
import '../../utils/token_history_service.dart';
import '../../utils/token_service.dart';

class GoogleService extends BaseStreamingAiService {
  final String? apiKey;

  GoogleService({String? baseUrl, required this.apiKey})
    : super(
        Dio(
          BaseOptions(
            baseUrl: baseUrl ?? BackendConfig.forBackend(ApiBackend.google).baseUrl,
            headers: {
              'Content-Type': 'application/json',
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
    // Google Gemini has a different format
    final contents = messages.map((msg) {
      return {
        'role': msg.role == MessageRole.assistant ? 'model' : 'user',
        'parts': [{'text': msg.content}],
      };
    }).toList();

    return {
      'contents': contents,
      'generationConfig': {
        'temperature': temperature,
        'maxOutputTokens': maxTokens,
      },
    };
  }

  @override
  String getChatEndpoint(String model) => '/models/$model:generateContent';

  @override
  Future<String> generateText(
    AIContextResult context, {
    required String model,
    CancelToken? cancelToken,
    String type = 'unknown',
  }) async {
    final messages = switch (context) {
      MessagesContext(:final messages) => messages,
      PromptContext(:final prompt) =>
          [ChatMessage(content: prompt, role: 'user')],
    };
    final inTokens = countContextTokens(context);

    // Add API key to URL for Google
    final url = '${dio.options.baseUrl}/models/$model:generateContent?key=$apiKey';

    final response = await retryWithBackoff(
      () => dio.post(
        url,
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

    final candidates = response.data['candidates'] as List?;
    if (candidates != null && candidates.isNotEmpty) {
      final content = candidates.first['content'];
      final parts = content['parts'] as List?;
      if (parts != null && parts.isNotEmpty) {
        final output = parts.first['text'] ?? '';
        final outTokens = countTokens(output);
        await TokenHistoryService.addCall(inTokens, outTokens, type);
        return output;
      }
    }

    return '';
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
      PromptContext(:final prompt) =>
          [ChatMessage(content: prompt, role: 'user')],
    };
    final inTokens = countContextTokens(context);
    StringBuffer outputBuffer = StringBuffer();
    int? apiCompletionTokens;

    try {
      // Add API key to URL for Google streaming
      final url = '${dio.options.baseUrl}/models/$model:generateContent?key=$apiKey';

      final response = await retryWithBackoff(
        () => dio.post(
          url,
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

      yield* parseSSEStream(response, outputBuffer,
        onUsageReceived: (promptTokens, completionTokens) {
          apiCompletionTokens = completionTokens;
        },
      );
    } catch (e) {
      if (e is DioException && e.type == DioExceptionType.cancel) {
        // Request was cancelled, log partial output
      } else {
        rethrow;
      }
    } finally {
      // Always log, regardless of how the stream ended (completion, exception, or cancellation)
      // Use API-provided tokens if available, otherwise calculate from output
      TokenCount outTokens;
      String tokenSource = 'tiktoken';
      int? cachedTokens;

      if (apiCompletionTokens != null) {
        outTokens = createActualTokenCount(apiCompletionTokens!);
        tokenSource = 'grok';
        cachedTokens = apiCompletionTokens;
      } else {
        outTokens = countTokens(outputBuffer.toString());
      }

      await TokenHistoryService.addCall(
        inTokens,
        outTokens,
        type,
        tokenSource: tokenSource,
        cachedTokens: cachedTokens,
      );
    }
  }

  @override
  Future<List<String>> fetchModels() async {
    // Google doesn't have a standard models endpoint, return known models
    return ['gemini-pro', 'gemini-pro-vision', 'gemini-1.5-pro', 'gemini-1.5-flash'];
  }
}
