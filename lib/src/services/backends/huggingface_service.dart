import 'package:dio/dio.dart';
import '../base_ai_service.dart';
import '../../models/chat_message.dart';
import '../../constants/api_config.dart';
import '../shared/backend_config.dart';
import '../shared/request_builder.dart';
import '../tool_capabilities.dart';

class HuggingFaceService extends BaseStreamingAiService {
  @override
  ToolCapabilities get toolCapabilities => ToolCapabilities.openAiCompatible;
  HuggingFaceService({String? baseUrl, required String apiKey})
    : super(
        Dio(
          BaseOptions(
            baseUrl:
                baseUrl ??
                BackendConfig.forBackend(ApiBackend.huggingface).baseUrl,
            headers: {
              'Content-Type': 'application/json',
              ...BackendConfig.forBackend(
                ApiBackend.huggingface,
              ).authStrategy.getHeaders(apiKey),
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
    return RequestBuilder.buildChatPayloadWithStreamOptions(
      messages: messages,
      model: model,
      temperature: temperature,
      maxTokens: maxTokens,
      stream: stream,
    );
  }

  @override
  Future<List<String>> fetchModels() async {
    try {
      final response = await retryWithBackoff(() => dio.get(modelsEndpoint));
      final data = response.data;
      List<dynamic> rawModels = const <dynamic>[];
      if (data is Map<String, dynamic> && data['data'] is List) {
        rawModels = data['data'] as List;
      } else if (data is List) {
        rawModels = data;
      }

      if (rawModels.isNotEmpty) {
        final models = rawModels
            .whereType<Map>()
            .map((item) => Map<String, dynamic>.from(item))
            .map(
              (item) =>
                  item['id']?.toString() ??
                  item['model']?.toString() ??
                  item['name']?.toString() ??
                  '',
            )
            .where((id) => id.isNotEmpty)
            .toSet()
            .toList();

        if (models.isNotEmpty) {
          return models;
        }
      }

      throw StateError('Hugging Face returned no models.');
    } on DioException catch (e) {
      final status = e.response?.statusCode;
      final statusSuffix = status != null ? ' (HTTP $status)' : '';
      throw Exception(
        'Failed to fetch Hugging Face models$statusSuffix: ${e.message ?? 'Unknown error'}',
      );
    } catch (e) {
      if (e is StateError) {
        rethrow;
      }
      throw Exception('Failed to fetch Hugging Face models: $e');
    }
  }
}
