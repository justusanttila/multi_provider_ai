import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:multi_provider_ai/multi_provider_ai.dart';

/// Answers every request with [events] as a server-sent event stream, and
/// keeps the request body it was sent. Given [later], the second request
/// gets the first of those, and so on.
class _SseAdapter implements HttpClientAdapter {
  _SseAdapter(this.events, {this.later = const []});

  final List<Object> events;
  final List<List<Object>> later;
  Map<String, dynamic>? sent;
  final bodies = <Map<String, dynamic>>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    sent = Map<String, dynamic>.from(options.data as Map);
    final events = bodies.isEmpty ? this.events : later[bodies.length - 1];
    bodies.add(sent!);
    final body = StringBuffer();
    for (final event in events) {
      body.write('data: ${event is String ? event : jsonEncode(event)}\n\n');
    }
    // One byte at a time, so no event arrives whole.
    final bytes = utf8.encode(body.toString());
    return ResponseBody(
      Stream.fromIterable([
        for (final byte in bytes) Uint8List.fromList([byte]),
      ]),
      200,
      headers: {
        Headers.contentTypeHeader: ['text/event-stream'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

/// Sends one event, then fails the way a reset socket does.
class _DroppingAdapter implements HttpClientAdapter {
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final controller = StreamController<Uint8List>();
    controller.add(
      Uint8List.fromList(
        utf8.encode('data: {"choices":[{"delta":{"content":"Hi"}}]}\n\n'),
      ),
    );
    scheduleMicrotask(() {
      controller.addError(const _SocketDrop('Connection reset by peer'));
      controller.close();
    });
    return ResponseBody(
      controller.stream,
      200,
      headers: {
        Headers.contentTypeHeader: ['text/event-stream'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

class _SocketDrop implements Exception {
  const _SocketDrop(this.message);
  final String message;
  @override
  String toString() => 'HttpException: $message';
}

final _tools = <ToolDefinition>[
  ToolDefinition(
    name: 'weather',
    description: 'Weather for a city.',
    inputSchema: {
      'type': 'object',
      'properties': {
        'city': {'type': 'string'},
      },
    },
  ),
  ToolDefinition(
    name: 'now',
    description: 'The time.',
    inputSchema: {'type': 'object', 'properties': {}},
  ),
];

Future<(ToolTurn, List<String>, int)> _stream(
  BaseStreamingAiService service,
  List<Object> events,
) async {
  final adapter = _SseAdapter(events);
  service.dio.httpClientAdapter = adapter;
  final text = <String>[];
  var started = 0;
  final turn = await service.generateToolTurnStreamWithOptions(
    MessagesContext([
      ChatMessage(content: 'Weather in Helsinki?', role: 'user'),
    ]),
    model: 'm',
    tools: _tools,
    onText: text.add,
    onToolCallStarted: () => started++,
  );
  expect(adapter.sent!['stream'], isTrue);
  return (turn, text, started);
}

void main() {
  test('every backend with screenplay tools streams its tool calls', () {
    final services = <BaseStreamingAiService>[
      OpenAIService(apiKey: 'k'),
      AnthropicService(apiKey: 'k'),
      MistralService(apiKey: 'k'),
      DeepSeekService(apiKey: 'k'),
      GrokService(apiKey: 'k'),
      TogetherService(apiKey: 'k'),
      GroqService(apiKey: 'k'),
      VeniceService(apiKey: 'k'),
      CohereService(apiKey: 'k'),
      HuggingFaceService(apiKey: 'k'),
      OpenRouterService(apiKey: 'k'),
      OpenaiCompatibleService(apiKey: 'k'),
      AzureOpenAIService(apiKey: 'k'),
    ];
    for (final service in services) {
      expect(
        service.toolCapabilities.streamingToolCalls,
        isTrue,
        reason: '${service.runtimeType}',
      );
      expect(service.toolCapabilities.nonStreamingToolCalls, isTrue);
    }
  });

  test('an OpenAI stream gives text and a call pieced together', () async {
    final (turn, text, started) = await _stream(OpenAIService(apiKey: 'k'), [
      {
        'choices': [
          {
            'delta': {'content': 'Checking. '},
          },
        ],
      },
      {
        'choices': [
          {
            'delta': {
              'tool_calls': [
                {
                  'index': 0,
                  'id': 'call_1',
                  'function': {'name': 'weather', 'arguments': '{"ci'},
                },
              ],
            },
          },
        ],
      },
      {
        'choices': [
          {
            'delta': {
              'tool_calls': [
                {
                  'index': 0,
                  'function': {'arguments': 'ty":"Helsinki"}'},
                },
              ],
            },
            'finish_reason': 'tool_calls',
          },
        ],
      },
      '[DONE]',
    ]);
    expect(text.join(), 'Checking. ');
    expect(started, 1);
    expect(turn.stopReason, 'tool_calls');
    expect(turn.toolCalls.single.id, 'call_1');
    expect(turn.toolCalls.single.arguments, {'city': 'Helsinki'});
  });

  group('Anthropic', () {
    List<Object> stream({
      String stopReason = 'tool_use',
      String secondPiece = 'ty": "Helsinki"}',
    }) => [
      {
        'type': 'message_start',
        'message': {
          'usage': {'input_tokens': 12, 'output_tokens': 1},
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
        'delta': {'type': 'text_delta', 'text': 'Checking. '},
      },
      {'type': 'content_block_stop', 'index': 0},
      {'type': 'ping'},
      {
        'type': 'content_block_start',
        'index': 1,
        'content_block': {
          'type': 'tool_use',
          'id': 'toolu_1',
          'name': 'weather',
          'input': <String, dynamic>{},
        },
      },
      {
        'type': 'content_block_delta',
        'index': 1,
        'delta': {'type': 'input_json_delta', 'partial_json': '{"ci'},
      },
      {
        'type': 'content_block_delta',
        'index': 1,
        'delta': {'type': 'input_json_delta', 'partial_json': secondPiece},
      },
      {'type': 'content_block_stop', 'index': 1},
      {
        'type': 'content_block_start',
        'index': 2,
        'content_block': {
          'type': 'tool_use',
          'id': 'toolu_2',
          'name': 'now',
          'input': <String, dynamic>{},
        },
      },
      {'type': 'content_block_stop', 'index': 2},
      {
        'type': 'message_delta',
        'delta': {'stop_reason': stopReason},
        'usage': {'output_tokens': 40},
      },
      {'type': 'message_stop'},
    ];

    test('streams text and pieces calls together', () async {
      final (turn, text, started) = await _stream(
        AnthropicService(apiKey: 'k'),
        stream(),
      );
      expect(text.join(), 'Checking. ');
      expect(started, 1);
      expect(turn.stopReason, 'tool_use');
      expect(turn.inputTokens, 12);
      expect(turn.outputTokens, 40);
      expect(turn.toolCalls.map((call) => call.id), ['toolu_1', 'toolu_2']);
      expect(turn.toolCalls.first.arguments, {'city': 'Helsinki'});
      // A call with no arguments streams no JSON.
      expect(turn.toolCalls.last.arguments, isEmpty);
    });

    test('hands out argument text call by call, without the text', () async {
      final service = AnthropicService(apiKey: 'k')
        ..dio.httpClientAdapter = _SseAdapter(stream());
      final deltas = <ToolArgumentsDelta>[];
      await service.generateToolTurnStreamWithOptions(
        MessagesContext([
          ChatMessage(content: 'Weather in Helsinki?', role: 'user'),
        ]),
        model: 'm',
        tools: _tools,
        onText: (_) {},
        onToolArgumentsDelta: deltas.add,
      );
      String argumentsOf(String tool) => deltas
          .where((delta) => delta.toolName == tool)
          .map((delta) => delta.text)
          .join();
      expect(argumentsOf('weather'), '{"city": "Helsinki"}');
      expect(argumentsOf('now'), '{}');
      expect(deltas.where((d) => d.toolName == 'weather').length, 2);
      expect(deltas.map((d) => d.text).join(), isNot(contains('Checking')));
    });

    test('arguments cut by the token limit say so', () async {
      await expectLater(
        _stream(
          AnthropicService(apiKey: 'k'),
          stream(stopReason: 'max_tokens', secondPiece: 'ty": "Hel'),
        ),
        throwsA(
          isA<MalformedToolArgumentsFailure>().having(
            (failure) => failure.message,
            'message',
            contains('output token limit'),
          ),
        ),
      );
    });

    test('keeps thinking blocks and sends them back unchanged', () async {
      final events = <Object>[
        {
          'type': 'message_start',
          'message': {
            'usage': {'input_tokens': 12},
          },
        },
        {
          'type': 'content_block_start',
          'index': 0,
          'content_block': {
            'type': 'thinking',
            'thinking': '',
            'signature': '',
          },
        },
        {
          'type': 'content_block_delta',
          'index': 0,
          'delta': {'type': 'signature_delta', 'signature': 'sig-1'},
        },
        {'type': 'content_block_stop', 'index': 0},
        {
          'type': 'content_block_start',
          'index': 1,
          'content_block': {'type': 'redacted_thinking', 'data': 'opaque'},
        },
        {'type': 'content_block_stop', 'index': 1},
        // The rest without the text block.
        ...stream().skip(4),
      ];
      final adapter = _SseAdapter(events, later: [events]);
      final service = AnthropicService(apiKey: 'k')
        ..dio.httpClientAdapter = adapter;
      final thinking = <String>[];
      final argumentProgress = <int>[];
      final turn = await service.generateToolTurnStreamWithOptions(
        MessagesContext([
          ChatMessage(content: 'Weather in Helsinki?', role: 'user'),
        ]),
        model: 'm',
        tools: _tools,
        onText: (_) {},
        onThinking: thinking.add,
        onToolArguments: argumentProgress.add,
      );
      // '{"city": "Helsinki"}' and '{}' for the call without arguments.
      expect(argumentProgress.last, 22);
      // Hidden thinking still says that it started.
      expect(thinking, isNotEmpty);
      expect(turn.thinkingBlocks, [
        {'type': 'thinking', 'thinking': '', 'signature': 'sig-1'},
        {'type': 'redacted_thinking', 'data': 'opaque'},
      ]);
      expect(turn.toolCalls, hasLength(2));

      await service.generateToolTurnStreamWithOptions(
        MessagesContext([
          ChatMessage(content: 'Weather in Helsinki?', role: 'user'),
          ChatMessage(
            content: turn.text,
            role: 'assistant',
            toolCalls: turn.toolCalls,
            thinkingBlocks: turn.thinkingBlocks,
          ),
          for (final call in turn.toolCalls)
            ChatMessage.toolResult(toolCallId: call.id, content: 'ok'),
        ]),
        model: 'm',
        tools: _tools,
        onText: (_) {},
      );
      final assistant = (adapter.bodies.last['messages'] as List)[1] as Map;
      final blocks = assistant['content'] as List;
      expect(blocks.take(2), turn.thinkingBlocks);
      expect(blocks.map((b) => (b as Map)['type']), [
        'thinking',
        'redacted_thinking',
        'tool_use',
        'tool_use',
      ]);
    });

    test('an error event fails the turn with its message', () async {
      await expectLater(
        _stream(AnthropicService(apiKey: 'k'), [
          {'type': 'message_start', 'message': <String, dynamic>{}},
          {
            'type': 'error',
            'error': {'type': 'overloaded_error', 'message': 'Overloaded'},
          },
        ]),
        throwsA(
          isA<ProviderInterruptedFailure>()
              .having(
                (failure) => failure.message,
                'message',
                contains('Overloaded'),
              )
              .having(
                (failure) => failure.context['errorType'],
                'errorType',
                'overloaded_error',
              ),
        ),
      );
    });
  });

  group('interrupted streams', () {
    test(
      'a stream that ends before its last event is an interruption',
      () async {
        await expectLater(
          _stream(OpenAIService(apiKey: 'k'), [
            {
              'choices': [
                {
                  'delta': {'content': 'Partial'},
                },
              ],
            },
          ]),
          throwsA(isA<ProviderInterruptedFailure>()),
        );
      },
    );

    test('an OpenAI-style error event is an interruption', () async {
      await expectLater(
        _stream(OpenAIService(apiKey: 'k'), [
          {
            'choices': [
              {
                'delta': {'content': 'Partial'},
              },
            ],
          },
          {
            'error': {'message': 'Upstream overloaded', 'code': 502},
          },
        ]),
        throwsA(
          isA<ProviderInterruptedFailure>().having(
            (failure) => failure.message,
            'message',
            contains('Upstream overloaded'),
          ),
        ),
      );
    });

    test('a connection that drops mid-stream is an interruption', () async {
      final service = OpenAIService(apiKey: 'k');
      service.dio.httpClientAdapter = _DroppingAdapter();
      await expectLater(
        service.generateToolTurnStreamWithOptions(
          MessagesContext([ChatMessage(content: 'Hi', role: 'user')]),
          model: 'm',
          tools: _tools,
          onText: (_) {},
        ),
        throwsA(
          isA<ProviderInterruptedFailure>().having(
            (failure) => failure.message,
            'message',
            contains('Connection reset'),
          ),
        ),
      );
    });
  });

  // DeepSeek's thinking mode refuses the request after a tool call unless
  // the turn's reasoning comes back with it.
  test(
    'DeepSeek gets its reasoning back in the request after a tool call',
    () async {
      final service = DeepSeekService(apiKey: 'k');
      final adapter = _SseAdapter(
        [
          {
            'choices': [
              {
                'delta': {'reasoning_content': 'Look up '},
              },
            ],
          },
          {
            'choices': [
              {
                'delta': {'reasoning_content': 'the weather.'},
              },
            ],
          },
          {
            'choices': [
              {
                'delta': {
                  'tool_calls': [
                    {
                      'index': 0,
                      'id': 'call_1',
                      'type': 'function',
                      'function': {
                        'name': 'weather',
                        'arguments': '{"city":"Helsinki"}',
                      },
                    },
                  ],
                },
                'finish_reason': 'tool_calls',
              },
            ],
          },
          '[DONE]',
        ],
        later: [
          [
            {
              'choices': [
                {
                  'delta': {'content': 'Sunny.'},
                  'finish_reason': 'stop',
                },
              ],
            },
            '[DONE]',
          ],
        ],
      );
      service.dio.httpClientAdapter = adapter;
      final coordinator = ToolCoordinator(
        service: service,
        tools: [
          RegisteredTool(
            definition: _tools.first,
            handler: (call, {cancelToken}) async =>
                ToolResult(toolCallId: call.id, content: 'sunny'),
          ),
        ],
      );

      final outcome = await coordinator.run(
        MessagesContext([
          ChatMessage(content: 'Weather in Helsinki?', role: 'user'),
        ]),
        model: 'deepseek-v4-pro',
      );

      expect(outcome.finalText, 'Sunny.');
      expect(adapter.bodies, hasLength(2));
      final sent = adapter.bodies[1]['messages'] as List;
      final assistant = sent.firstWhere((m) => m['role'] == 'assistant') as Map;
      expect(assistant['reasoning_content'], 'Look up the weather.');
    },
  );

  test(
    'a call without arguments may stream none, or an empty string',
    () async {
      for (final arguments in [null, '']) {
        final (turn, _, _) = await _stream(OpenAIService(apiKey: 'k'), [
          {
            'choices': [
              {
                'delta': {
                  'tool_calls': [
                    {
                      'index': 0,
                      'id': 'a',
                      'function': {'name': 'now', 'arguments': ?arguments},
                    },
                  ],
                },
                'finish_reason': 'tool_calls',
              },
            ],
          },
          '[DONE]',
        ]);
        expect(turn.toolCalls.single.name, 'now');
        expect(turn.toolCalls.single.arguments, isEmpty);

        final whole = OpenAIService(apiKey: 'k').parseToolTurn({
          'choices': [
            {
              'message': {
                'tool_calls': [
                  {
                    'id': 'a',
                    'function': {'name': 'now', 'arguments': arguments},
                  },
                ],
              },
              'finish_reason': 'tool_calls',
            },
          ],
        });
        expect(whole.toolCalls.single.arguments, isEmpty);
      }
    },
  );

  test('calls streamed without an index stay apart', () async {
    Map<String, Object?> event(
      String? id,
      String? name,
      String arguments, [
      String? finish,
    ]) => {
      'choices': [
        {
          'delta': {
            'tool_calls': [
              {
                'id': ?id,
                'function': {'name': ?name, 'arguments': arguments},
              },
            ],
          },
          'finish_reason': finish,
        },
      ],
    };
    final (turn, _, _) = await _stream(OpenAIService(apiKey: 'k'), [
      event('a', 'weather', '{"city":'),
      event(null, null, '"Oslo"}'),
      event('b', 'weather', '{"city":'),
      event('', '', '"Turku"}', 'tool_calls'),
      '[DONE]',
    ]);
    expect(
      [for (final call in turn.toolCalls) (call.id, call.arguments['city'])],
      [('a', 'Oslo'), ('b', 'Turku')],
    );
  });

  test('an id and name sent empty first are taken once they come', () async {
    Map<String, Object?> event(String id, String name, String arguments) => {
      'choices': [
        {
          'delta': {
            'tool_calls': [
              {
                'index': 0,
                'id': id,
                'function': {'name': name, 'arguments': arguments},
              },
            ],
          },
          'finish_reason': 'tool_calls',
        },
      ],
    };
    final (turn, _, _) = await _stream(OpenAIService(apiKey: 'k'), [
      event('', '', ''),
      event('a', 'now', '{}'),
      '[DONE]',
    ]);
    expect(turn.toolCalls.single.id, 'a');
    expect(turn.toolCalls.single.name, 'now');
  });
}
