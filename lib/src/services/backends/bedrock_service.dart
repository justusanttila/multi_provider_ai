import 'package:dio/dio.dart';
import '../base_ai_service.dart';
import '../../models/ai_context_result.dart';
import '../../models/chat_message.dart';
import '../../constants/api_config.dart';
import '../shared/backend_config.dart';
import '../../utils/token_history_service.dart';

class BedrockService extends BaseStreamingAiService {
  BedrockService({String? baseUrl, required String apiKey})
    : super(
        Dio(
          BaseOptions(
            baseUrl: baseUrl ?? BackendConfig.forBackend(ApiBackend.bedrock).baseUrl,
            headers: {
              'Content-Type': 'application/json',
              // AWS Bedrock requires complex authentication with AWS credentials
              // This is a simplified version - in practice, you'd need AWS SDK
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
    // AWS Bedrock has different formats per model
    // This is a simplified implementation
    return {
      'modelId': model,
      'contentType': 'application/json',
      'accept': 'application/json',
      'body': {
        'messages': messages.map((m) => {'role': m.role, 'content': m.content}).toList(),
        'max_tokens': maxTokens,
        'temperature': temperature,
      },
    };
  }

  @override
  String getChatEndpoint(String model) => '/model/invoke';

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
        '/model/$model/invoke',
        data: {
          'messages': messages.map((m) => {'role': m.role, 'content': m.content}).toList(),
          'max_tokens': 4096,
          'temperature': 0.6,
        },
        cancelToken: cancelToken,
      ),
    );

    final output = response.data['outputs']?[0]?['text'] ?? '';
    final outTokens = countTokens(output);
    await TokenHistoryService.addCall(inTokens, outTokens, type);
    return output;
  }

  @override
  Future<List<String>> fetchModels() async {
    // AWS Bedrock has many models available
    return ['anthropic.claude-3-sonnet-20240229-v1:0', 'anthropic.claude-3-haiku-20240307-v1:0', 'meta.llama2-70b-chat-v1'];
  }
}
