import '../models/sampling_settings.dart';

/// API configuration constants
class ApiConfig {
  // OpenAI
  static const String openaiBaseUrl = 'https://api.openai.com/v1';
  static const String openaiDefaultModel = '';

  // Grok
  static const String grokBaseUrl = 'https://api.x.ai/v1';
  static const String grokDefaultModel = '';

  // OpenAI Compatible (formerly Kobold)
  static const String openaiCompatibleDefaultModel = '';

  // Venice
  static const String veniceBaseUrl = 'https://api.venice.ai/api/v1';
  static const String veniceDefaultModel = '';

  // Anthropic
  static const String anthropicBaseUrl = 'https://api.anthropic.com/v1';
  static const String anthropicDefaultModel = '';

  // Google
  static const String googleBaseUrl =
      'https://generativelanguage.googleapis.com/v1beta';
  static const String googleDefaultModel = '';

  // Mistral
  static const String mistralBaseUrl = 'https://api.mistral.ai/v1';
  static const String mistralDefaultModel = '';

  // Cohere
  static const String cohereBaseUrl = 'https://api.cohere.com/compatibility/v1';
  static const String cohereDefaultModel = '';

  // OpenRouter
  static const String openrouterBaseUrl = 'https://openrouter.ai/api/v1';
  static const String openrouterDefaultModel = '';
  // Temporary package-level attribution defaults; app integrations should
  // override these with app-specific values.
  static const String openrouterDefaultAppName = 'multi_provider_ai';
  static const String openrouterDefaultSiteUrl = 'https://example.com';

  // Together AI
  static const String togetherBaseUrl = 'https://api.together.xyz/v1';
  static const String togetherDefaultModel = '';

  // Groq
  static const String groqBaseUrl = 'https://api.groq.com/openai/v1';
  static const String groqDefaultModel = '';

  // Replicate
  static const String replicateBaseUrl = 'https://api.replicate.com/v1';
  static const String replicateDefaultModel = '';

  // Hugging Face
  static const String huggingfaceBaseUrl = 'https://router.huggingface.co/v1';
  static const String huggingfaceDefaultModel = '';

  // Azure OpenAI
  static const String azureOpenaiDefaultModel = '';

  // AWS Bedrock
  static const String bedrockBaseUrl =
      'https://bedrock-runtime.us-east-1.amazonaws.com';
  static const String bedrockDefaultModel = '';

  // DeepSeek
  static const String deepseekBaseUrl = 'https://api.deepseek.com/v1';
  static const String deepseekDefaultModel = '';

  // Chat endpoints
  static const String chatCompletionsEndpoint = '/chat/completions';
  static const String modelsEndpoint = '/models';

  // Defaults
  static const double defaultTemperature = 0.7;
  static const int defaultMaxTokens = 4096;
}

/// API backend enum
enum ApiBackend {
  anthropic,
  bedrock,
  azureOpenai,
  cohere,
  deepseek,
  google,
  groq,
  grok,
  huggingface,
  mistral,
  openai,
  openaicompatible,
  openrouter,
  replicate,
  together,
  venice;

  String get displayName {
    switch (this) {
      case ApiBackend.anthropic:
        return 'Anthropic';
      case ApiBackend.bedrock:
        return 'AWS Bedrock';
      case ApiBackend.azureOpenai:
        return 'Azure OpenAI';
      case ApiBackend.cohere:
        return 'Cohere';
      case ApiBackend.deepseek:
        return 'DeepSeek';
      case ApiBackend.google:
        return 'Google Gemini';
      case ApiBackend.groq:
        return 'Groq';
      case ApiBackend.grok:
        return 'Grok';
      case ApiBackend.huggingface:
        return 'Hugging Face';
      case ApiBackend.mistral:
        return 'Mistral AI';
      case ApiBackend.openai:
        return 'OpenAI';
      case ApiBackend.openaicompatible:
        return 'OpenAI Compatible';
      case ApiBackend.openrouter:
        return 'OpenRouter';
      case ApiBackend.replicate:
        return 'Replicate';
      case ApiBackend.together:
        return 'Together AI';
      case ApiBackend.venice:
        return 'Venice';
    }
  }

  /// Whether this backend honors a caller-chosen temperature. Anthropic and
  /// OpenAI no longer receive one (their current models refuse any value but
  /// their own), so a temperature control should not be offered for them.
  bool get supportsTemperature => switch (this) {
    ApiBackend.anthropic || ApiBackend.openai => false,
    _ => true,
  };

  /// The sampling settings besides temperature that this backend takes.
  /// Anthropic and OpenAI take none for the same reason as temperature.
  /// Gemini and Bedrock have their own request shapes and take what those
  /// carry for every model; the OpenAI-style providers take what their API
  /// documents. A custom provider gets all of them, since a local server
  /// (llama.cpp, LM Studio, vLLM) reads them and the others ignore them.
  Set<SamplingParam> get samplingParams => switch (this) {
    ApiBackend.anthropic ||
    ApiBackend.openai ||
    ApiBackend.replicate => const {},
    ApiBackend.google => const {SamplingParam.topP, SamplingParam.topK},
    ApiBackend.bedrock ||
    ApiBackend.groq ||
    ApiBackend.grok => const {SamplingParam.topP},
    ApiBackend.mistral ||
    ApiBackend.cohere ||
    ApiBackend.deepseek ||
    ApiBackend.huggingface ||
    ApiBackend.azureOpenai => const {
      SamplingParam.topP,
      SamplingParam.frequencyPenalty,
      SamplingParam.presencePenalty,
    },
    ApiBackend.openrouter ||
    ApiBackend.together ||
    ApiBackend.venice ||
    ApiBackend.openaicompatible => SamplingParam.values.toSet(),
  };

  /// The thinking levels this backend takes, empty when it has no such
  /// setting. Its models may take fewer: "off" is refused by most that always
  /// think. Claude and Gemini are not offered "off" at all, since their
  /// current models refuse it, and neither is Gemini "max".
  Set<ThinkingLevel> get thinkingLevels => switch (this) {
    ApiBackend.openai ||
    ApiBackend.azureOpenai ||
    ApiBackend.openrouter ||
    ApiBackend.together ||
    ApiBackend.venice ||
    ApiBackend.deepseek ||
    ApiBackend.grok ||
    ApiBackend.openaicompatible => ThinkingLevel.values.toSet(),
    ApiBackend.anthropic => const {
      ThinkingLevel.low,
      ThinkingLevel.medium,
      ThinkingLevel.high,
      ThinkingLevel.max,
    },
    ApiBackend.google => const {
      ThinkingLevel.low,
      ThinkingLevel.medium,
      ThinkingLevel.high,
    },
    ApiBackend.mistral || ApiBackend.groq => const {
      ThinkingLevel.off,
      ThinkingLevel.low,
      ThinkingLevel.medium,
      ThinkingLevel.high,
    },
    ApiBackend.bedrock ||
    ApiBackend.cohere ||
    ApiBackend.huggingface ||
    ApiBackend.replicate => const {},
  };

  static ApiBackend fromString(String value) {
    return ApiBackend.values.firstWhere(
      (e) => e.name == value,
      orElse: () => ApiBackend.openai,
    );
  }
}
