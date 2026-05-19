import '../../constants/api_config.dart';
import './auth_strategies.dart';

/// Configuration for each AI backend
class BackendConfig {
  final String baseUrl;
  final String defaultModel;
  final AuthStrategy authStrategy;

  const BackendConfig({
    required this.baseUrl,
    required this.defaultModel,
    required this.authStrategy,
  });

  /// Get configuration for a specific backend
  static BackendConfig forBackend(ApiBackend backend) {
    switch (backend) {
      case ApiBackend.anthropic:
        return BackendConfig(
          baseUrl: ApiConfig.anthropicBaseUrl,
          defaultModel: ApiConfig.anthropicDefaultModel,
          authStrategy: AnthropicAuthStrategy(),
        );
      case ApiBackend.bedrock:
        return BackendConfig(
          baseUrl: '', // AWS Bedrock has complex auth
          defaultModel: ApiConfig.bedrockDefaultModel,
          authStrategy: BearerAuthStrategy(),
        );
      case ApiBackend.azureOpenai:
        return BackendConfig(
          baseUrl: '', // Will be set from user config
          defaultModel: ApiConfig.azureOpenaiDefaultModel,
          authStrategy: BearerAuthStrategy(),
        );
      case ApiBackend.cohere:
        return BackendConfig(
          baseUrl: ApiConfig.cohereBaseUrl,
          defaultModel: ApiConfig.cohereDefaultModel,
          authStrategy: BearerAuthStrategy(),
        );
      case ApiBackend.deepseek:
        return BackendConfig(
          baseUrl: ApiConfig.deepseekBaseUrl,
          defaultModel: ApiConfig.deepseekDefaultModel,
          authStrategy: BearerAuthStrategy(),
        );
      case ApiBackend.google:
        return BackendConfig(
          baseUrl: ApiConfig.googleBaseUrl,
          defaultModel: ApiConfig.googleDefaultModel,
          authStrategy: QueryParamAuthStrategy(),
        );
      case ApiBackend.groq:
        return BackendConfig(
          baseUrl: ApiConfig.groqBaseUrl,
          defaultModel: ApiConfig.groqDefaultModel,
          authStrategy: BearerAuthStrategy(),
        );
      case ApiBackend.grok:
        return BackendConfig(
          baseUrl: ApiConfig.grokBaseUrl,
          defaultModel: ApiConfig.grokDefaultModel,
          authStrategy: BearerAuthStrategy(),
        );
      case ApiBackend.huggingface:
        return BackendConfig(
          baseUrl: ApiConfig.huggingfaceBaseUrl,
          defaultModel: ApiConfig.huggingfaceDefaultModel,
          authStrategy: BearerAuthStrategy(),
        );
      case ApiBackend.mistral:
        return BackendConfig(
          baseUrl: ApiConfig.mistralBaseUrl,
          defaultModel: ApiConfig.mistralDefaultModel,
          authStrategy: BearerAuthStrategy(),
        );
      case ApiBackend.openai:
        return BackendConfig(
          baseUrl: ApiConfig.openaiBaseUrl,
          defaultModel: ApiConfig.openaiDefaultModel,
          authStrategy: BearerAuthStrategy(),
        );
      case ApiBackend.openaicompatible:
        return BackendConfig(
          baseUrl: '', // Will be set from user config
          defaultModel: ApiConfig.openaiCompatibleDefaultModel,
          authStrategy: BearerAuthStrategy(),
        );
      case ApiBackend.openrouter:
        return BackendConfig(
          baseUrl: ApiConfig.openrouterBaseUrl,
          defaultModel: ApiConfig.openrouterDefaultModel,
          authStrategy: BearerAuthStrategy(),
        );
      case ApiBackend.replicate:
        return BackendConfig(
          baseUrl: ApiConfig.replicateBaseUrl,
          defaultModel: ApiConfig.replicateDefaultModel,
          authStrategy: BearerAuthStrategy(),
        );
      case ApiBackend.together:
        return BackendConfig(
          baseUrl: ApiConfig.togetherBaseUrl,
          defaultModel: ApiConfig.togetherDefaultModel,
          authStrategy: BearerAuthStrategy(),
        );
      case ApiBackend.venice:
        return BackendConfig(
          baseUrl: ApiConfig.veniceBaseUrl,
          defaultModel: ApiConfig.veniceDefaultModel,
          authStrategy: BearerAuthStrategy(),
        );
    }
  }
}
