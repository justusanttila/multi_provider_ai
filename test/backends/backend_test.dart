import 'package:flutter_test/flutter_test.dart';
import 'package:multi_provider_ai/src/services/backends/openai_service.dart';
import 'package:multi_provider_ai/src/services/backends/anthropic_service.dart';
import 'package:multi_provider_ai/src/services/backends/deepseek_service.dart';
import 'package:multi_provider_ai/src/services/backends/mistral_service.dart';
import 'package:multi_provider_ai/src/services/backends/grok_service.dart';
import 'package:multi_provider_ai/src/services/backends/groq_service.dart';
import 'package:multi_provider_ai/src/services/backends/cohere_service.dart';
import 'package:multi_provider_ai/src/services/backends/google_service.dart';
import 'package:multi_provider_ai/src/services/backends/openrouter_service.dart';
import 'package:multi_provider_ai/src/models/chat_message.dart';
import 'package:multi_provider_ai/src/models/tool_calling.dart';

void main() {
  group('OpenAI backend', () {
    test('constructor sets correct base URL by default', () {
      final service = OpenAIService(apiKey: 'sk-test');
      expect(service.dio.options.baseUrl, equals('https://api.openai.com/v1'));
    });

    test('constructor accepts custom base URL', () {
      final service = OpenAIService(
        apiKey: 'sk-test',
        baseUrl: 'https://custom.openai.com/v1',
      );
      expect(
        service.dio.options.baseUrl,
        equals('https://custom.openai.com/v1'),
      );
    });

    test('constructor sets Bearer auth header', () {
      final service = OpenAIService(apiKey: 'sk-mykey');
      final headers = service.dio.options.headers;
      expect(headers['Authorization'], equals('Bearer sk-mykey'));
      expect(headers['Content-Type'], equals('application/json'));
    });

    test('buildRequestPayload returns standard chat payload', () {
      final service = OpenAIService(apiKey: 'sk-test');
      final payload = service.buildRequestPayload(
        messages: [ChatMessage(content: 'Hi', role: 'user')],
        model: 'gpt-4o',
        temperature: 0.7,
        maxTokens: 4096,
        stream: true,
      );

      expect(payload['model'], equals('gpt-4o'));
      expect(payload['max_completion_tokens'], equals(4096));
      expect(payload['stream'], isTrue);
      expect(payload['messages'], isA<List>());
      expect(payload['messages'].length, equals(1));
      expect(payload['messages'][0]['role'], equals('user'));
      expect(payload['messages'][0]['content'], equals('Hi'));
    });

    // GPT-5 and the o-series answer `max_tokens`, or any temperature but
    // their own, with a 400.
    test('sends no temperature and the newer output limit', () {
      final payload = OpenAIService(apiKey: 'sk-test').buildRequestPayload(
        messages: [ChatMessage(content: 'Hi', role: 'user')],
        model: 'gpt-5',
        temperature: 0.6,
        maxTokens: 4096,
        stream: false,
      );
      expect(payload.containsKey('temperature'), isFalse);
      expect(payload.containsKey('max_tokens'), isFalse);
      expect(payload['max_completion_tokens'], 4096);
    });

    test('getChatEndpoint returns standard endpoint', () {
      final service = OpenAIService(apiKey: 'sk-test');
      expect(service.getChatEndpoint('gpt-4o'), equals('/chat/completions'));
    });
  });

  group('Anthropic backend', () {
    test('constructor sets correct base URL', () {
      final service = AnthropicService(apiKey: 'sk-ant-test');
      expect(
        service.dio.options.baseUrl,
        equals('https://api.anthropic.com/v1'),
      );
    });

    test('constructor sets x-api-key header (not Bearer)', () {
      final service = AnthropicService(apiKey: 'sk-ant-test');
      final headers = service.dio.options.headers;
      expect(headers['x-api-key'], equals('sk-ant-test'));
      expect(headers['anthropic-version'], equals('2023-06-01'));
    });

    test('buildRequestPayload extracts system prompts separately', () {
      final service = AnthropicService(apiKey: 'sk-ant-test');
      final payload = service.buildRequestPayload(
        messages: [
          ChatMessage(content: 'You are helpful.', role: 'system'),
          ChatMessage(content: 'Hello', role: 'user'),
        ],
        model: 'claude-sonnet-4-20250514',
        temperature: 0.7,
        maxTokens: 4096,
        stream: true,
      );

      expect(payload['model'], equals('claude-sonnet-4-20250514'));
      expect(payload['system'], equals('You are helpful.'));
      expect(payload['messages'].length, equals(1));
      expect(payload['messages'][0]['role'], equals('user'));
      expect(payload['max_tokens'], equals(4096));
      expect(payload['stream'], isTrue);
    });

    // From Opus 4.7 on, any temperature but the default is a 400.
    test('sends no temperature, with or without tools', () {
      final service = AnthropicService(apiKey: 'sk-ant-test');
      final messages = [ChatMessage(content: 'Hi', role: 'user')];
      final plain = service.buildRequestPayload(
        messages: messages,
        model: 'claude-opus-4-7',
        temperature: 0.6,
        maxTokens: 4096,
        stream: true,
      );
      final tools = service.buildToolRequestPayload(
        messages: messages,
        model: 'claude-opus-4-7',
        tools: const [],
      );
      expect(plain.containsKey('temperature'), isFalse);
      expect(tools.containsKey('temperature'), isFalse);
      expect(plain['max_tokens'], 4096);
    });

    test('getChatEndpoint returns Anthropic-specific endpoint', () {
      final service = AnthropicService(apiKey: 'sk-ant-test');
      expect(
        service.getChatEndpoint('claude-sonnet-4-20250514'),
        equals('/messages'),
      );
    });
  });

  group('DeepSeek backend', () {
    test('constructor sets correct base URL', () {
      final service = DeepSeekService(apiKey: 'sk-deepseek-test');
      expect(
        service.dio.options.baseUrl,
        equals('https://api.deepseek.com/v1'),
      );
    });

    test('buildRequestPayload returns standard chat payload', () {
      final service = DeepSeekService(apiKey: 'sk-test');
      final payload = service.buildRequestPayload(
        messages: [ChatMessage(content: 'Hi', role: 'user')],
        model: 'deepseek-chat',
        temperature: 0.5,
        maxTokens: 8192,
        stream: false,
      );

      expect(payload['model'], equals('deepseek-chat'));
      expect(payload['temperature'], equals(0.5));
      expect(payload['max_tokens'], equals(8192));
      expect(payload['stream'], isFalse);
    });

    // Thinking mode refuses a tool loop's next request without the turn's
    // reasoning; earlier turns' reasoning would only take up the context.
    test('sends back the reasoning of the turn in progress only', () {
      final service = DeepSeekService(apiKey: 'sk-test');
      final call = ToolCall(id: 'c1', name: 'read', arguments: const {});
      final payload = service.buildRequestPayload(
        messages: [
          ChatMessage(content: 'Earlier question', role: 'user'),
          ChatMessage(
            content: 'Earlier answer',
            role: 'assistant',
            thinkingContent: 'old thoughts',
          ),
          ChatMessage(content: 'Tighten act two', role: 'user'),
          ChatMessage(
            content: '',
            role: 'assistant',
            toolCalls: [call],
            thinkingContent: 'read scene 12 first',
          ),
          ChatMessage.toolResult(toolCallId: 'c1', content: 'scene text'),
        ],
        model: 'deepseek-v4-pro',
        temperature: 0.6,
        maxTokens: 8192,
        stream: true,
      );
      final sent = payload['messages'] as List;
      expect(sent[1].containsKey('reasoning_content'), isFalse);
      expect(sent[3]['reasoning_content'], 'read scene 12 first');
      expect(sent[4].containsKey('reasoning_content'), isFalse);
    });

    test('other backends send no reasoning back', () {
      final payload = OpenAIService(apiKey: 'sk-test').buildRequestPayload(
        messages: [
          ChatMessage(content: 'Hi', role: 'user'),
          ChatMessage(
            content: '',
            role: 'assistant',
            toolCalls: [ToolCall(id: 'c1', name: 'read', arguments: const {})],
            thinkingContent: 'thoughts',
          ),
        ],
        model: 'gpt-5',
        temperature: 0.6,
        maxTokens: 4096,
        stream: true,
      );
      expect(
        (payload['messages'] as List)[1].containsKey('reasoning_content'),
        isFalse,
      );
    });
  });

  group('Mistral backend', () {
    test('constructor sets correct base URL', () {
      final service = MistralService(apiKey: 'mistral-key');
      expect(service.dio.options.baseUrl, equals('https://api.mistral.ai/v1'));
    });

    test('buildRequestPayload includes model', () {
      final service = MistralService(apiKey: 'mistral-key');
      final payload = service.buildRequestPayload(
        messages: [ChatMessage(content: 'Hi', role: 'user')],
        model: 'mistral-large-latest',
        temperature: 0.3,
        maxTokens: 2048,
        stream: true,
      );

      expect(payload['model'], equals('mistral-large-latest'));
    });
  });

  group('Grok backend', () {
    test('constructor sets correct base URL', () {
      final service = GrokService(apiKey: 'xai-key');
      expect(service.dio.options.baseUrl, equals('https://api.x.ai/v1'));
    });

    test('buildRequestPayload includes stream_options for streaming', () {
      final service = GrokService(apiKey: 'xai-key');
      final payload = service.buildRequestPayload(
        messages: [ChatMessage(content: 'Hi', role: 'user')],
        model: 'grok-3',
        temperature: 0.7,
        maxTokens: 4096,
        stream: true,
      );

      expect(payload['stream_options'], isNotNull);
      expect(payload['stream_options']['include_usage'], isTrue);
    });
  });

  group('Groq backend', () {
    test('constructor sets correct base URL', () {
      final service = GroqService(apiKey: 'gsk-test');
      expect(
        service.dio.options.baseUrl,
        equals('https://api.groq.com/openai/v1'),
      );
    });
  });

  group('Cohere backend', () {
    test('constructor sets correct base URL', () {
      final service = CohereService(apiKey: 'cohere-key');
      expect(
        service.dio.options.baseUrl,
        equals('https://api.cohere.com/compatibility/v1'),
      );
    });
  });

  group('Google backend', () {
    test('constructor sets correct base URL', () {
      final service = GoogleService(apiKey: 'google-key');
      expect(
        service.dio.options.baseUrl,
        equals('https://generativelanguage.googleapis.com/v1beta'),
      );
    });

    test('constructor stores apiKey separately (query-param auth)', () {
      final service = GoogleService(apiKey: 'my-google-key');
      expect(service.apiKey, equals('my-google-key'));
    });

    test('getChatEndpoint builds model-specific endpoint', () {
      final service = GoogleService(apiKey: 'google-key');
      final endpoint = service.getChatEndpoint('gemini-2.0-flash');
      // Should be /models/gemini-2.0-flash:generateContent
      expect(endpoint, contains('gemini-2.0-flash'));
      expect(endpoint, contains('generateContent'));
      expect(endpoint, contains('models/'));
    });
  });

  group('OpenRouter backend', () {
    test('constructor sets correct base URL', () {
      final service = OpenRouterService(apiKey: 'or-key');
      expect(
        service.dio.options.baseUrl,
        equals('https://openrouter.ai/api/v1'),
      );
      expect(service.toolCapabilities.streamingToolCalls, isTrue);
    });

    test('constructor sets HTTP-Referer and X-Title headers', () {
      final service = OpenRouterService(
        apiKey: 'or-key',
        siteUrl: 'https://myapp.com',
        appName: 'MyApp',
      );
      final headers = service.dio.options.headers;
      expect(headers['HTTP-Referer'], equals('https://myapp.com'));
      expect(headers['X-Title'], equals('MyApp'));
    });
  });
}
