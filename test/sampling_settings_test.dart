import 'package:flutter_test/flutter_test.dart';
import 'package:multi_provider_ai/multi_provider_ai.dart';

const _all = SamplingSettings(
  topP: 0.95,
  topK: 64,
  minP: 0.05,
  repetitionPenalty: 1.1,
  frequencyPenalty: 0.2,
  presencePenalty: 0.3,
);

/// The request body [backend] would send, made through the factory as the
/// apps make their services.
Map<String, dynamic> _payload(ApiBackend backend, {bool tools = false}) {
  final service = AiServiceFactory.createService(
    backend: backend,
    apiKey: 'key',
    baseUrl: 'https://example.com',
    sampling: _all,
  ) as BaseStreamingAiService;
  final messages = [ChatMessage(role: 'user', content: 'Begin.')];
  return tools
      ? service.buildToolRequestPayload(
          messages: messages,
          model: 'model',
          tools: const [],
          temperature: 1.0,
        )
      : service.buildRequestPayload(
          messages: messages,
          model: 'model',
          temperature: 1.0,
          maxTokens: 1024,
          stream: true,
        );
}

void main() {
  test('a custom provider gets every setting, the repetition penalty under '
      'both names', () {
    for (final tools in [false, true]) {
      final payload = _payload(ApiBackend.openaicompatible, tools: tools);
      expect(payload, containsPair('temperature', 1.0));
      expect(payload, containsPair('top_p', 0.95));
      expect(payload, containsPair('top_k', 64));
      expect(payload, containsPair('min_p', 0.05));
      expect(payload, containsPair('repetition_penalty', 1.1));
      expect(payload, containsPair('repeat_penalty', 1.1));
      expect(payload, containsPair('frequency_penalty', 0.2));
      expect(payload, containsPair('presence_penalty', 0.3));
    }
  });

  test('a provider gets only the settings it takes', () {
    final mistral = _payload(ApiBackend.mistral);
    expect(mistral, containsPair('top_p', 0.95));
    expect(mistral, containsPair('presence_penalty', 0.3));
    expect(mistral.keys, isNot(contains('top_k')));
    expect(mistral.keys, isNot(contains('min_p')));

    final groq = _payload(ApiBackend.groq);
    expect(groq, containsPair('top_p', 0.95));
    expect(groq.keys, isNot(contains('frequency_penalty')));
  });

  test('Anthropic and OpenAI get none of them', () {
    for (final backend in [ApiBackend.anthropic, ApiBackend.openai]) {
      final payload = _payload(backend);
      for (final key in ['top_p', 'top_k', 'min_p', 'repetition_penalty']) {
        expect(payload.keys, isNot(contains(key)), reason: '$backend $key');
      }
    }
  });

  test('Gemini and Bedrock carry them in their own request shapes', () {
    for (final tools in [false, true]) {
      final gemini = _payload(ApiBackend.google, tools: tools);
      expect(gemini['generationConfig'], containsPair('topP', 0.95));
      expect(gemini['generationConfig'], containsPair('topK', 64));
      final bedrock = _payload(ApiBackend.bedrock, tools: tools);
      expect(bedrock['inferenceConfig'], containsPair('topP', 0.95));
      expect(bedrock['inferenceConfig'].keys, isNot(contains('topK')));
    }
  });

  test('a setting left to the provider is not sent', () {
    final service = AiServiceFactory.createService(
      backend: ApiBackend.together,
      apiKey: 'key',
      sampling: const SamplingSettings(topK: 40),
    ) as BaseStreamingAiService;
    final payload = service.buildRequestPayload(
      messages: [ChatMessage(role: 'user', content: 'Begin.')],
      model: 'model',
      temperature: 0.7,
      maxTokens: 1024,
      stream: false,
    );
    expect(payload, containsPair('top_k', 40));
    for (final key in ['top_p', 'min_p', 'presence_penalty']) {
      expect(payload.keys, isNot(contains(key)));
    }
  });

  test('settings survive a round trip through JSON', () {
    expect(SamplingSettings.fromJson(_all.toJson()), _all);
    expect(SamplingSettings.fromJson(const {}), SamplingSettings.none);
    expect(
      _all.withValue(SamplingParam.topK, null).only({SamplingParam.topK}),
      SamplingSettings.none,
    );
  });

  group('the thinking level', () {
    Map<String, dynamic> payload(
      ApiBackend backend,
      ThinkingLevel? level, {
      String model = 'model',
      bool tools = false,
    }) {
      final service = AiServiceFactory.createService(
        backend: backend,
        apiKey: 'key',
        baseUrl: 'https://example.com',
        sampling: SamplingSettings(thinking: level),
      ) as BaseStreamingAiService;
      final messages = [ChatMessage(role: 'user', content: 'Begin.')];
      return tools
          ? service.buildToolRequestPayload(
              messages: messages,
              model: model,
              tools: const [],
            )
          : service.buildRequestPayload(
              messages: messages,
              model: model,
              temperature: 1.0,
              maxTokens: 1024,
              stream: true,
            );
    }

    test('goes out in the shape each provider asks for', () {
      for (final tools in [false, true]) {
        Object? sent(ApiBackend backend, ThinkingLevel level, String key) =>
            payload(backend, level, tools: tools)[key];
        const low = ThinkingLevel.low;
        const off = ThinkingLevel.off;
        const max = ThinkingLevel.max;

        expect(sent(ApiBackend.openai, low, 'reasoning_effort'), 'low');
        expect(sent(ApiBackend.openai, off, 'reasoning_effort'), 'none');
        expect(sent(ApiBackend.openai, max, 'reasoning_effort'), 'xhigh');
        expect(sent(ApiBackend.grok, max, 'reasoning_effort'), 'xhigh');
        expect(sent(ApiBackend.openrouter, low, 'reasoning'), {
          'effort': 'low',
        });
        expect(sent(ApiBackend.openrouter, off, 'reasoning'), {
          'effort': 'none',
        });
        expect(sent(ApiBackend.venice, max, 'reasoning_effort'), 'max');
        expect(sent(ApiBackend.venice, off, 'reasoning'), {'enabled': false});
        expect(sent(ApiBackend.together, off, 'reasoning'), {'enabled': false});
        expect(sent(ApiBackend.deepseek, low, 'reasoning_effort'), 'low');
        expect(sent(ApiBackend.deepseek, off, 'thinking'), {
          'type': 'disabled',
        });
        expect(sent(ApiBackend.anthropic, low, 'output_config'), {
          'effort': 'low',
        });
        expect(sent(ApiBackend.openaicompatible, off, 'chat_template_kwargs'), {
          'enable_thinking': false,
        });
      }
    });

    test('is a level for Gemini, and a budget for its 2.5 models', () {
      for (final tools in [false, true]) {
        Object? sent(String model) =>
            (payload(
                  ApiBackend.google,
                  ThinkingLevel.low,
                  model: model,
                  tools: tools,
                )['generationConfig']
                as Map)['thinkingConfig'];
        expect(sent('gemini-3.8-flash'), {'thinkingLevel': 'low'});
        expect(sent('gemini-2.5-pro'), {'thinkingBudget': 2048});
      }
    });

    test('is left out when not set, or not one the provider takes', () {
      for (final backend in ApiBackend.values) {
        if (backend == ApiBackend.replicate) continue;
        final plain = payload(backend, null);
        for (final level in ThinkingLevel.values) {
          final takes = backend.thinkingLevels.contains(level);
          expect(
            '${payload(backend, level)}' == '$plain',
            !takes,
            reason: '$backend $level',
          );
        }
      }
    });

    test('is kept beside the other settings', () {
      final both = _all.withThinking(ThinkingLevel.low);
      expect(both, isNot(_all));
      expect(SamplingSettings.fromJson(both.toJson()), both);
      expect(both.withValue(SamplingParam.topK, 5).thinking, ThinkingLevel.low);
      expect(both.withThinking(null), _all);
      expect(
        SamplingSettings.fromJson(const {'thinking': 'enormous'}),
        SamplingSettings.none,
      );
    });
  });
}
