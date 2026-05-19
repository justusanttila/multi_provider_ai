import '../constants/api_config.dart';
import './ai_service.dart';
import './base_ai_service.dart';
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
  /// Create an AI service for the specified backend.
  ///
  /// Pass [thinkingConfig] and/or [stopTokens] to override the service's
  /// defaults after construction (e.g. Gemma 4 → gemma4ChannelTags + `<turn|>`
  /// stop token).
  static AiService createService({
    required ApiBackend backend,
    String? apiKey,
    String? baseUrl,
    ThinkingTokenConfig? thinkingConfig,
    List<String>? stopTokens,
  }) {
    final config = BackendConfig.forBackend(backend);
    final raw = _rawService(backend: backend, apiKey: apiKey, baseUrl: baseUrl, config: config);
    return _configured(raw, thinkingConfig, stopTokens);
  }

  static AiService _rawService({
    required ApiBackend backend,
    String? apiKey,
    String? baseUrl,
    required BackendConfig config,
  }) {
    switch (backend) {
      case ApiBackend.openai:
        return OpenAIService(
          apiKey: apiKey ?? '',
          baseUrl: baseUrl ?? config.baseUrl,
        );
      case ApiBackend.grok:
        return GrokService(
          apiKey: apiKey,
          baseUrl: baseUrl ?? config.baseUrl,
        );
      case ApiBackend.venice:
        return VeniceService(
          apiKey: apiKey ?? '',
          baseUrl: baseUrl ?? config.baseUrl,
        );
      case ApiBackend.openaicompatible:
        return OpenaiCompatibleService(
          apiKey: apiKey ?? '',
          baseUrl: baseUrl ?? config.baseUrl,
        );
      case ApiBackend.anthropic:
        return AnthropicService(
          apiKey: apiKey ?? '',
          baseUrl: baseUrl ?? config.baseUrl,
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

  /// Apply an optional [thinkingConfig] and/or [stopTokens] override to a
  /// service after construction, if the service supports it.
  static AiService _configured(
    AiService service,
    ThinkingTokenConfig? thinkingConfig,
    List<String>? stopTokens,
  ) {
    if ((thinkingConfig != null || stopTokens != null) &&
        service is BaseStreamingAiService) {
      service.applyConfig(
          thinkingConfig: thinkingConfig, stopTokens: stopTokens);
    }
    return service;
  }

  /// Get the default model for a backend
  static String getDefaultModel(ApiBackend backend) {
    return BackendConfig.forBackend(backend).defaultModel;
  }

  /// Check if a backend requires an API key
  static bool requiresApiKey(ApiBackend backend) {
    final config = BackendConfig.forBackend(backend);
    return config.authStrategy is! NoAuthStrategy;
  }
}
