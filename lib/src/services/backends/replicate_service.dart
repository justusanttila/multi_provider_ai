import 'package:dio/dio.dart';
import '../base_ai_service.dart';
import '../../models/ai_context_result.dart';
import '../../models/chat_message.dart';
import '../../constants/api_config.dart';
import '../shared/backend_config.dart';
import '../../utils/token_history_service.dart';

class ReplicateService extends BaseStreamingAiService {
  ReplicateService({String? baseUrl, required String apiKey})
    : super(
        Dio(
          BaseOptions(
            baseUrl: baseUrl ?? BackendConfig.forBackend(ApiBackend.replicate).baseUrl,
            headers: {
              'Content-Type': 'application/json',
              'Authorization': 'Token $apiKey',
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
        'messages': messages.map((m) => {'role': m.role, 'content': m.content}).toList(),
        'temperature': temperature,
        'max_tokens': maxTokens,
        'stream': stream,
      },
    };
  }

  @override
  String getChatEndpoint(String model) => '/predictions';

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

    final response = await retryWithBackoff(
      () => dio.post(
        getChatEndpoint(model),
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

    // Replicate returns a prediction URL, need to poll for result
    final predictionUrl = response.data['urls']['get'];
    final resultResponse = await dio.get(predictionUrl);

    if (resultResponse.data['status'] == 'succeeded') {
      final output = resultResponse.data['output'] ?? '';
      final outTokens = countTokens(output);
      await TokenHistoryService.addCall(inTokens, outTokens, type);
      return output;
    }

    return '';
  }

  @override
  Future<List<String>> fetchModels() async {
    // Replicate doesn't have a simple models endpoint
    return ['meta/llama-2-70b-chat', 'meta/llama-2-13b-chat', 'codellama/code-llama-34b-instruct'];
  }
}
