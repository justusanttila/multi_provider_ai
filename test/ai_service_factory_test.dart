import 'package:flutter_test/flutter_test.dart';
import 'package:multi_provider_ai/src/constants/api_config.dart';
import 'package:multi_provider_ai/src/services/ai_service_factory.dart';
import 'package:multi_provider_ai/src/services/backends/openai_service.dart';
import 'package:multi_provider_ai/src/services/backends/anthropic_service.dart';
import 'package:multi_provider_ai/src/services/backends/google_service.dart';
import 'package:multi_provider_ai/src/services/backends/grok_service.dart';
import 'package:multi_provider_ai/src/services/backends/deepseek_service.dart';
import 'package:multi_provider_ai/src/services/backends/mistral_service.dart';
import 'package:multi_provider_ai/src/services/backends/cohere_service.dart';
import 'package:multi_provider_ai/src/services/backends/openrouter_service.dart';
import 'package:multi_provider_ai/src/services/backends/together_service.dart';
import 'package:multi_provider_ai/src/services/backends/groq_service.dart';
import 'package:multi_provider_ai/src/services/backends/replicate_service.dart';
import 'package:multi_provider_ai/src/services/backends/huggingface_service.dart';
import 'package:multi_provider_ai/src/services/backends/azure_openai_service.dart';
import 'package:multi_provider_ai/src/services/backends/bedrock_service.dart';
import 'package:multi_provider_ai/src/services/backends/venice_service.dart';
import 'package:multi_provider_ai/src/services/backends/openaicompatible_service.dart';

void main() {
  group('AiServiceFactory', () {
    test('creates OpenAIService for openai backend', () {
      final service = AiServiceFactory.createService(
        backend: ApiBackend.openai,
        apiKey: 'test-key',
      );
      expect(service, isA<OpenAIService>());
    });

    test('creates AnthropicService for anthropic backend', () {
      final service = AiServiceFactory.createService(
        backend: ApiBackend.anthropic,
        apiKey: 'test-key',
      );
      expect(service, isA<AnthropicService>());
    });

    test('creates GoogleService for google backend', () {
      final service = AiServiceFactory.createService(
        backend: ApiBackend.google,
        apiKey: 'test-key',
      );
      expect(service, isA<GoogleService>());
    });

    test('creates GrokService for grok backend', () {
      final service = AiServiceFactory.createService(
        backend: ApiBackend.grok,
        apiKey: 'test-key',
      );
      expect(service, isA<GrokService>());
    });

    test('creates DeepSeekService for deepseek backend', () {
      final service = AiServiceFactory.createService(
        backend: ApiBackend.deepseek,
        apiKey: 'test-key',
      );
      expect(service, isA<DeepSeekService>());
    });

    test('creates MistralService for mistral backend', () {
      final service = AiServiceFactory.createService(
        backend: ApiBackend.mistral,
        apiKey: 'test-key',
      );
      expect(service, isA<MistralService>());
    });

    test('creates CohereService for cohere backend', () {
      final service = AiServiceFactory.createService(
        backend: ApiBackend.cohere,
        apiKey: 'test-key',
      );
      expect(service, isA<CohereService>());
    });

    test('creates OpenRouterService for openrouter backend', () {
      final service = AiServiceFactory.createService(
        backend: ApiBackend.openrouter,
        apiKey: 'test-key',
      );
      expect(service, isA<OpenRouterService>());
    });

    test('creates TogetherService for together backend', () {
      final service = AiServiceFactory.createService(
        backend: ApiBackend.together,
        apiKey: 'test-key',
      );
      expect(service, isA<TogetherService>());
    });

    test('creates GroqService for groq backend', () {
      final service = AiServiceFactory.createService(
        backend: ApiBackend.groq,
        apiKey: 'test-key',
      );
      expect(service, isA<GroqService>());
    });

    test('creates ReplicateService for replicate backend', () {
      final service = AiServiceFactory.createService(
        backend: ApiBackend.replicate,
        apiKey: 'test-key',
      );
      expect(service, isA<ReplicateService>());
    });

    test('creates HuggingFaceService for huggingface backend', () {
      final service = AiServiceFactory.createService(
        backend: ApiBackend.huggingface,
        apiKey: 'test-key',
      );
      expect(service, isA<HuggingFaceService>());
    });

    test('creates AzureOpenAIService for azureOpenai backend', () {
      final service = AiServiceFactory.createService(
        backend: ApiBackend.azureOpenai,
        apiKey: 'test-key',
      );
      expect(service, isA<AzureOpenAIService>());
    });

    test('creates BedrockService for bedrock backend', () {
      final service = AiServiceFactory.createService(
        backend: ApiBackend.bedrock,
        apiKey: 'test-key',
      );
      expect(service, isA<BedrockService>());
    });

    test('creates VeniceService for venice backend', () {
      final service = AiServiceFactory.createService(
        backend: ApiBackend.venice,
        apiKey: 'test-key',
      );
      expect(service, isA<VeniceService>());
    });

    test('creates OpenaiCompatibleService for openaicompatible backend', () {
      final service = AiServiceFactory.createService(
        backend: ApiBackend.openaicompatible,
        apiKey: 'test-key',
      );
      expect(service, isA<OpenaiCompatibleService>());
    });

    test('OpenAI-compatible backends permit a blank API key', () {
      expect(
        AiServiceFactory.requiresApiKey(ApiBackend.openaicompatible),
        isFalse,
      );
      expect(
        () => AiServiceFactory.createService(
          backend: ApiBackend.openaicompatible,
          apiKey: '',
        ),
        returnsNormally,
      );
    });
  });
}
