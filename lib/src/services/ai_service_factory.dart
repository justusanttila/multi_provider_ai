import '../constants/api_config.dart';
import '../models/sampling_settings.dart';
import './ai_service.dart';
import './base_ai_service.dart';
import './model_fetch_exception.dart';
import './thinking_token_parser.dart';
import './shared/backend_config.dart';
import './shared/auth_strategies.dart';
import './backends/openai_service.dart';
import './backends/grok_service.dart';
import './backends/venice_service.dart';
import './backends/openaicompatible_service.dart';
import './backends/anthropic_service.dart';
import './backends/google_service.dart';
import './backends/mistral_service.dart';
import './backends/cohere_service.dart';
import './backends/openrouter_service.dart';
import './backends/together_service.dart';
import './backends/groq_service.dart';
import './backends/replicate_service.dart';
import './backends/huggingface_service.dart';
import './backends/azure_openai_service.dart';
import './backends/bedrock_service.dart';
import './backends/deepseek_service.dart';

/// Factory for creating AI service instances
class AiServiceFactory {
  /// Fetches the models advertised by one configured backend. Keeping this at
  /// the factory prevents consumers from duplicating backend construction.
  ///
  /// Every failure arrives as a [ModelFetchException], so a caller can tell a
  /// network problem from a provider that answered with an error.
  static Future<List<String>> fetchModels({
    required ApiBackend backend,
    String? apiKey,
    String? baseUrl,
    Duration? receiveTimeout,
  }) async {
    final service = createService(
      backend: backend,
      apiKey: apiKey,
      baseUrl: baseUrl,
      receiveTimeout: receiveTimeout,
    );
    try {
      return await service.fetchModels();
    } catch (error) {
      final host = service is BaseStreamingAiService
          ? Uri.tryParse(service.dio.options.baseUrl)?.host
          : null;
      throw ModelFetchException.from(
        error,
        host: host == null || host.isEmpty ? null : host,
      );
    }
  }

  /// Create an AI service for the specified backend.
  ///
  /// Pass [thinkingConfig] to override the service's parser config after
  /// construction. Of [sampling], only what [backend] takes
  /// ([ApiBackend.samplingParams], [ApiBackend.thinkingLevels]) goes into its
  /// requests.
  static AiService createService({
    required ApiBackend backend,
    String? apiKey,
    String? baseUrl,
    Duration? receiveTimeout,
    String? openRouterAppName,
    String? openRouterSiteUrl,
    String azureApiVersion = '2024-02-15-preview',
    ThinkingTokenConfig? thinkingConfig,
    bool promptCaching = false,
    SamplingSettings sampling = SamplingSettings.none,
  }) {
    final config = BackendConfig.forBackend(backend);
    final raw = _rawService(
      backend: backend,
      apiKey: apiKey,
      baseUrl: baseUrl,
      receiveTimeout: receiveTimeout,
      config: config,
      openRouterAppName: openRouterAppName,
      openRouterSiteUrl: openRouterSiteUrl,
      azureApiVersion: azureApiVersion,
      promptCaching: promptCaching,
    );
    final service = _configured(raw, thinkingConfig);
    if (service is BaseStreamingAiService) {
      service.applyConfig(
        sampling: sampling.only(
          backend.samplingParams,
          thinkingLevels: backend.thinkingLevels,
        ),
      );
    }
    return service;
  }

  static AiService _rawService({
    required ApiBackend backend,
    String? apiKey,
    String? baseUrl,
    Duration? receiveTimeout,
    required BackendConfig config,
    String? openRouterAppName,
    String? openRouterSiteUrl,
    required String azureApiVersion,
    bool promptCaching = false,
  }) {
    switch (backend) {
      case ApiBackend.openai:
        return OpenAIService(
          apiKey: apiKey ?? '',
          baseUrl: baseUrl ?? config.baseUrl,
        );
      case ApiBackend.grok:
        return GrokService(apiKey: apiKey, baseUrl: baseUrl ?? config.baseUrl);
      case ApiBackend.venice:
        return VeniceService(
          apiKey: apiKey ?? '',
          baseUrl: baseUrl ?? config.baseUrl,
        );
      case ApiBackend.openaicompatible:
        return OpenaiCompatibleService(
          apiKey: apiKey ?? '',
          baseUrl: baseUrl ?? config.baseUrl,
          receiveTimeout: receiveTimeout,
        );
      case ApiBackend.anthropic:
        return AnthropicService(
          apiKey: apiKey ?? '',
          baseUrl: baseUrl ?? config.baseUrl,
          promptCaching: promptCaching,
        );
      case ApiBackend.google:
        return GoogleService(
          apiKey: apiKey ?? '',
          baseUrl: baseUrl ?? config.baseUrl,
        );
      case ApiBackend.mistral:
        return MistralService(
          apiKey: apiKey ?? '',
          baseUrl: baseUrl ?? config.baseUrl,
        );
      case ApiBackend.cohere:
        return CohereService(
          apiKey: apiKey ?? '',
          baseUrl: baseUrl ?? config.baseUrl,
        );
      case ApiBackend.openrouter:
        return OpenRouterService(
          apiKey: apiKey ?? '',
          baseUrl: baseUrl ?? config.baseUrl,
          appName: openRouterAppName,
          siteUrl: openRouterSiteUrl,
        );
      case ApiBackend.together:
        return TogetherService(
          apiKey: apiKey ?? '',
          baseUrl: baseUrl ?? config.baseUrl,
        );
      case ApiBackend.groq:
        return GroqService(
          apiKey: apiKey ?? '',
          baseUrl: baseUrl ?? config.baseUrl,
        );
      case ApiBackend.replicate:
        return ReplicateService(
          apiKey: apiKey ?? '',
          baseUrl: baseUrl ?? config.baseUrl,
        );
      case ApiBackend.huggingface:
        return HuggingFaceService(
          apiKey: apiKey ?? '',
          baseUrl: baseUrl ?? config.baseUrl,
        );
      case ApiBackend.azureOpenai:
        return AzureOpenAIService(
          apiKey: apiKey ?? '',
          baseUrl: baseUrl ?? config.baseUrl,
          apiVersion: azureApiVersion,
        );
      case ApiBackend.bedrock:
        return BedrockService(
          apiKey: apiKey ?? '',
          baseUrl: baseUrl ?? config.baseUrl,
        );
      case ApiBackend.deepseek:
        return DeepSeekService(
          apiKey: apiKey ?? '',
          baseUrl: baseUrl ?? config.baseUrl,
        );
    }
  }

  /// Apply an optional [thinkingConfig] override to a service after
  /// construction, if the service supports it.
  static AiService _configured(
    AiService service,
    ThinkingTokenConfig? thinkingConfig,
  ) {
    if (thinkingConfig != null && service is BaseStreamingAiService) {
      service.applyConfig(thinkingConfig: thinkingConfig);
    }
    return service;
  }

  /// Get the default model for a backend
  static String getDefaultModel(ApiBackend backend) {
    return BackendConfig.forBackend(backend).defaultModel;
  }

  /// Check if a backend requires an API key
  static bool requiresApiKey(ApiBackend backend) {
    // OpenAI-compatible servers include local, keyless implementations such
    // as KoboldCpp. A supplied key is still forwarded when present.
    if (backend == ApiBackend.openaicompatible) return false;
    final config = BackendConfig.forBackend(backend);
    return config.authStrategy is! NoAuthStrategy;
  }
}
