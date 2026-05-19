import 'package:dio/dio.dart';
import '../base_ai_service.dart';
import '../../models/ai_context_result.dart';
import '../../models/chat_message.dart';
import '../../constants/api_config.dart';
import '../shared/backend_config.dart';
import '../../utils/token_history_service.dart';

class HuggingFaceService extends BaseStreamingAiService {
  HuggingFaceService({String? baseUrl, required String apiKey})
    : super(
        Dio(
          BaseOptions(
            baseUrl: baseUrl ?? BackendConfig.forBackend(ApiBackend.huggingface).baseUrl,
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
    // HuggingFace has a different format
    final prompt = messages.map((m) => '${m.role}: ${m.content}').join('\n');
    return {
      'inputs': prompt,
      'parameters': {
        'max_new_tokens': maxTokens,
        'temperature': temperature,
        'do_sample': true,
      },
      'stream': stream,
    };
  }

  @override
  String getChatEndpoint(String model) => '/$model';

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
        '/$model',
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

    final output = response.data[0]['generated_text'] ?? '';
    final outTokens = countTokens(output);
    await TokenHistoryService.addCall(inTokens, outTokens, type);
    return output;
  }

  @override
  Future<List<String>> fetchModels() async {
    // HuggingFace doesn't have a simple models endpoint for chat models
    return ['microsoft/DialoGPT-medium', 'facebook/blenderbot-400M-distill', 'microsoft/DialoGPT-large'];
  }
}
