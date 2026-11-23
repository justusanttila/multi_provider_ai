import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:multi_provider_ai/multi_provider_ai.dart';

/// Answers every request with [events] as a server-sent event stream and
/// keeps the last request body.
class _SseAdapter implements HttpClientAdapter {
  _SseAdapter(this.events);

  final List<Object> events;
  Map<String, dynamic>? sent;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    sent = Map<String, dynamic>.from(options.data as Map);
    final body = StringBuffer();
    for (final event in events) {
      body.write('data: ${jsonEncode(event)}\n\n');
    }
    return ResponseBody(
      Stream.value(Uint8List.fromList(utf8.encode(body.toString()))),
      200,
      headers: {
        Headers.contentTypeHeader: ['text/event-stream'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

final _tool = ToolDefinition(
  name: 'submit',
  description: 'Submit.',
  inputSchema: {
    'type': 'object',
    'properties': {
      'text': {'type': 'string'},
    },
  },
);

MessagesContext _context() => MessagesContext([
  ChatMessage(content: 'Rules.', role: 'system'),
  ChatMessage(content: 'Hello', role: 'user'),
]);

void main() {
  group('Anthropic eager input streaming', () {
    List<dynamic> tools({required bool stream}) =>
        AnthropicService(apiKey: 'k').buildToolRequestPayload(
              messages: _context().messages,
              model: 'claude-opus-5-5',
              tools: [_tool],
              stream: stream,
            )['tools']
            as List<dynamic>;

    test('is on for streamed tool turns, so arguments arrive as written', () {
      expect(tools(stream: true).single['eager_input_streaming'], isTrue);
    });

    test('is left out of non-streamed requests', () {
      expect(
        (tools(stream: false).single as Map).containsKey(
          'eager_input_streaming',
        ),
        isFalse,
      );
    });
  });

  group('Anthropic prompt caching', () {
    test('is off unless asked for', () {
      final payload = AnthropicService(apiKey: 'k').buildToolRequestPayload(
        messages: _context().messages,
        model: 'claude-opus-5-5',
        tools: [_tool],
      );
      expect(payload.containsKey('cache_control'), isFalse);
    });

    test('adds automatic cache_control to tool and text requests', () {
      final service = AnthropicService(apiKey: 'k', promptCaching: true);
      final toolPayload = service.buildToolRequestPayload(
        messages: _context().messages,
        model: 'claude-opus-5-5',
        tools: [_tool],
      );
      expect(toolPayload['cache_control'], {'type': 'ephemeral'});
      final textPayload = service.buildRequestPayload(
        messages: _context().messages,
        model: 'claude-opus-5-5',
        temperature: 0.3,
        maxTokens: 100,
        stream: false,
      );
      expect(textPayload['cache_control'], {'type': 'ephemeral'});
    });

    test('the factory passes promptCaching to Anthropic', () {
      final service = AiServiceFactory.createService(
        backend: ApiBackend.anthropic,
        apiKey: 'k',
        promptCaching: true,
      );
      expect((service as AnthropicService).promptCaching, isTrue);
    });

    test('a non-streamed turn reports cache reads and writes', () {
      final turn = AnthropicService(apiKey: 'k').parseToolTurn({
        'content': [
          {'type': 'text', 'text': 'ok'},
        ],
        'stop_reason': 'end_turn',
        'usage': {
          'input_tokens': 12,
          'output_tokens': 3,
          'cache_read_input_tokens': 4000,
          'cache_creation_input_tokens': 900,
        },
      });
      expect(turn.cacheReadInputTokens, 4000);
      expect(turn.cacheCreationInputTokens, 900);
      // Anthropic's input count leaves the cache out; the prompt has it.
      expect(turn.promptTokens, 12 + 4000 + 900);
      expect(turn.contextTokens, 12 + 4000 + 900 + 3);
      final copy = ToolTurn.fromJson(
        jsonDecode(jsonEncode(turn.toJson())) as Map<String, dynamic>,
      );
      expect(copy, turn);
    });

    test('a streamed turn reports cache reads and writes', () async {
      final service = AnthropicService(apiKey: 'k', promptCaching: true);
      final adapter = _SseAdapter([
        {
          'type': 'message_start',
          'message': {
            'usage': {
              'input_tokens': 10,
              'cache_read_input_tokens': 5000,
              'cache_creation_input_tokens': 200,
            },
          },
        },
        {
          'type': 'content_block_start',
          'index': 0,
          'content_block': {'type': 'text', 'text': ''},
        },
        {
          'type': 'content_block_delta',
          'index': 0,
          'delta': {'type': 'text_delta', 'text': 'Hi'},
        },
        {'type': 'content_block_stop', 'index': 0},
        {
          'type': 'message_delta',
          'delta': {'stop_reason': 'end_turn'},
          'usage': {'output_tokens': 2},
        },
        {'type': 'message_stop'},
      ]);
      service.dio.httpClientAdapter = adapter;
      final turn = await service.generateToolTurnStreamWithOptions(
        _context(),
        model: 'claude-opus-5-5',
        tools: [_tool],
        onText: (_) {},
      );
      expect(adapter.sent!['cache_control'], {'type': 'ephemeral'});
      expect(turn.cacheReadInputTokens, 5000);
      expect(turn.cacheCreationInputTokens, 200);
      expect(turn.promptTokens, 5210);
      expect(turn.contextTokens, 5212);
      expect(turn.text, 'Hi');
    });
  });

  test('OpenAI-compatible turns report cached prompt tokens', () {
    final turn = OpenAIService(apiKey: 'k').parseToolTurn({
      'choices': [
        {
          'message': {'content': 'ok'},
          'finish_reason': 'stop',
        },
      ],
      'usage': {
        'prompt_tokens': 3000,
        'completion_tokens': 5,
        'prompt_tokens_details': {'cached_tokens': 2048},
      },
    });
    expect(turn.cacheReadInputTokens, 2048);
    expect(turn.cacheCreationInputTokens, isNull);
    // prompt_tokens already counts the cached ones.
    expect(turn.promptTokens, 3000);
    expect(turn.contextTokens, 3005);
  });

  test('a turn without usage has no context count', () {
    expect(ToolTurn(text: 'x').promptTokens, isNull);
    expect(ToolTurn(text: 'x').contextTokens, isNull);
  });
}
