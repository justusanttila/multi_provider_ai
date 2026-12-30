import 'package:dio/dio.dart';

import '../base_ai_service.dart';
import '../../models/chat_message.dart';
import '../../constants/api_config.dart';
import '../../utils/error_messages.dart';
import '../shared/backend_config.dart';
import '../shared/request_builder.dart';
import '../shared/thinking_fields.dart';
import '../tool_capabilities.dart';

class AzureOpenAIService extends BaseStreamingAiService {
  @override
  ToolCapabilities get toolCapabilities =>
      ToolCapabilities.openAiCompatibleStreaming;
  final String apiVersion;

  AzureOpenAIService({
    String? baseUrl,
    required String apiKey,
    this.apiVersion = '2024-02-15-preview',
  }) : super(
         Dio(
           BaseOptions(
             baseUrl:
                 baseUrl ??
                 BackendConfig.forBackend(ApiBackend.azureOpenai).baseUrl,
             headers: {
               'Content-Type': 'application/json',
               'api-key':
                   apiKey, // Azure uses api-key header instead of Authorization
             },
             queryParameters: {'api-version': apiVersion},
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
      sampling: sampling,
      extraParams: ThinkingFields.openAi(sampling.thinking),
    );
  }

  @override
  String getChatEndpoint(String model) {
    final deployment = Uri.encodeComponent(model);
    return '/openai/deployments/$deployment/chat/completions';
  }

  @override
  String get modelsEndpoint => '/openai/deployments';

  @override
  Future<List<String>> fetchModels() async {
    Future<List<String>> parseFromPath(String path) async {
      final response = await retryWithBackoff(() => dio.get(path));
      if (response.statusCode != 200) {
        throw Exception(ErrorMessages.modelsFetchFailed);
      }

      final data = response.data;
      List<dynamic> rawItems = const <dynamic>[];

      if (data is Map<String, dynamic>) {
        if (data['data'] is List) {
          rawItems = data['data'] as List;
        } else if (data['value'] is List) {
          rawItems = data['value'] as List;
        }
      }

      final models = rawItems
          .whereType<Map>()
          .map((item) {
            final typed = Map<String, dynamic>.from(item);
            return (typed['id'] ?? typed['name'] ?? typed['model'])
                    ?.toString() ??
                '';
          })
          .where((id) => id.isNotEmpty)
          .toSet()
          .toList();

      if (models.isEmpty) {
        throw Exception(ErrorMessages.modelsFetchFailed);
      }

      return models;
    }

    try {
      return await parseFromPath(modelsEndpoint);
    } on DioException catch (error) {
      // Only a missing or failing endpoint is worth the older path; a
      // network failure or a rejected key would fail there the same way.
      if (error.type != DioExceptionType.badResponse ||
          const {401, 403}.contains(error.response?.statusCode)) {
        rethrow;
      }
      return parseFromPath('/openai/models');
    } catch (_) {
      return parseFromPath('/openai/models');
    }
  }
}
