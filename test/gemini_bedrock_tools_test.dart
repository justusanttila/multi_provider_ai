import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:multi_provider_ai/multi_provider_ai.dart';

/// Answers each request with the next of [responses]: a list of events is
/// sent as a server-sent event stream, anything else as one JSON body.
class _Adapter implements HttpClientAdapter {
  _Adapter(this.responses);

  final List<Object> responses;
  final requests = <RequestOptions>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final response = responses[requests.length];
    requests.add(options);
    if (response is List) {
      final body = StringBuffer();
      for (final event in response) {
        body.write('data: ${jsonEncode(event)}\r\n\r\n');
      }
      return ResponseBody.fromString(
        body.toString(),
        200,
        headers: {
          Headers.contentTypeHeader: ['text/event-stream'],
        },
      );
    }
    return ResponseBody.fromString(
      jsonEncode(response),
      200,
      headers: {
        Headers.contentTypeHeader: ['application/json'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

final _weather = ToolDefinition(
  name: 'weather',
  description: 'Weather for a city.',
  inputSchema: {
    'type': 'object',
    'properties': {
      'city': {'type': 'string'},
    },
    'required': ['city'],
    'additionalProperties': false,
  },
);

final _weatherTool = RegisteredTool(
  definition: _weather,
  handler: (call, {cancelToken}) async => ToolResult(
    toolCallId: call.id,
    content: 'Sunny in ${call.arguments['city']}',
  ),
);

Map<String, dynamic> _geminiCall({
  required String name,
  required Map<String, dynamic> args,
  String? signature,
}) => {
  'functionCall': {'name': name, 'args': args},
  'thoughtSignature': ?signature,
};

void main() {
  group('Gemini', () {
    test('claims tool calling, streamed and whole', () {
      final capabilities = GoogleService(apiKey: 'k').toolCapabilities;
      expect(capabilities.nonStreamingToolCalls, isTrue);
      expect(capabilities.streamingToolCalls, isTrue);
      expect(capabilities.toolResultContinuation, isTrue);
      expect(capabilities.forcedToolChoice, isTrue);
    });

    test('sends calls back with their signatures and names each result', () {
      final service = GoogleService(apiKey: 'k');
      final payload = service.buildToolRequestPayload(
        model: 'gemini-3-pro',
        tools: [_weather],
        toolChoice: const ToolChoice.named('weather'),
        messages: [
          ChatMessage(content: 'Be brief.', role: 'system'),
          ChatMessage(content: 'Weather?', role: 'user'),
          ChatMessage(
            content: 'Checking.',
            role: 'assistant',
            toolCalls: [
              ToolCall(
                id: 'fc-1',
                name: 'weather',
                arguments: {'city': 'Oulu'},
                signature: 'SIG',
              ),
              ToolCall(
                id: 'gemini-call-1-0',
                name: 'weather',
                arguments: {'city': 'Turku'},
              ),
            ],
          ),
          ChatMessage.toolResult(toolCallId: 'fc-1', content: 'Rain'),
          ChatMessage.toolResult(
            toolCallId: 'gemini-call-1-0',
            content: 'No data',
            isError: true,
          ),
        ],
      );

      expect(payload['systemInstruction'], {
        'parts': [
          {'text': 'Be brief.'},
        ],
      });
      final contents = payload['contents'] as List;
      expect(contents, hasLength(3));
      expect(contents[1], {
        'role': 'model',
        'parts': [
          {'text': 'Checking.'},
          {
            'functionCall': {
              'id': 'fc-1',
              'name': 'weather',
              'args': {'city': 'Oulu'},
            },
            'thoughtSignature': 'SIG',
          },
          {
            // A made-up id is never sent; Gemini did not give one.
            'functionCall': {
              'name': 'weather',
              'args': {'city': 'Turku'},
            },
          },
        ],
      });
      // Both results in one user content, after all of the calls.
      expect(contents[2], {
        'role': 'user',
        'parts': [
          {
            'functionResponse': {
              'id': 'fc-1',
              'name': 'weather',
              'response': {'result': 'Rain'},
            },
          },
          {
            'functionResponse': {
              'name': 'weather',
              'response': {'error': 'No data'},
            },
          },
        ],
      });
      final declaration =
          ((payload['tools'] as List).single as Map)['functionDeclarations']
              as List;
      expect(
        (declaration.single as Map)['parametersJsonSchema'],
        _weather.inputSchema,
      );
      expect(payload['toolConfig'], {
        'functionCallingConfig': {
          'mode': 'ANY',
          'allowedFunctionNames': ['weather'],
        },
      });
    });

    test('reads a whole turn with its signature and thoughts', () {
      final turn = GoogleService(apiKey: 'k').parseToolTurn({
        'candidates': [
          {
            'content': {
              'role': 'model',
              'parts': [
                {'text': 'Thinking about it', 'thought': true},
                {'text': 'Let me check.'},
                _geminiCall(
                  name: 'weather',
                  args: {'city': 'Oulu'},
                  signature: 'SIG',
                ),
              ],
            },
            'finishReason': 'STOP',
          },
        ],
        'usageMetadata': {'promptTokenCount': 12, 'candidatesTokenCount': 5},
      });

      expect(turn.text, 'Let me check.');
      expect(turn.thinking, 'Thinking about it');
      expect(turn.stopReason, 'stop');
      expect(turn.inputTokens, 12);
      final call = turn.toolCalls.single;
      expect(call.name, 'weather');
      expect(call.arguments, {'city': 'Oulu'});
      expect(call.signature, 'SIG');
      expect(call.id, isNotEmpty);
    });

    test('a malformed function call fails as bad arguments', () {
      expect(
        () => GoogleService(apiKey: 'k').parseToolTurn({
          'candidates': [
            {'finishReason': 'MALFORMED_FUNCTION_CALL'},
          ],
        }),
        throwsA(isA<MalformedToolArgumentsFailure>()),
      );
    });

    test(
      'a tool loop streams, keeps the signature and sends it back',
      () async {
        final service = GoogleService(apiKey: 'secret');
        final adapter = _Adapter([
          [
            {
              'candidates': [
                {
                  'content': {
                    'role': 'model',
                    'parts': [
                      {'text': 'Checking '},
                    ],
                  },
                },
              ],
            },
            {
              'candidates': [
                {
                  'content': {
                    'role': 'model',
                    'parts': [
                      _geminiCall(
                        name: 'weather',
                        args: {'city': 'Oulu'},
                        signature: 'SIG',
                      ),
                    ],
                  },
                  'finishReason': 'STOP',
                },
              ],
              'usageMetadata': {
                'promptTokenCount': 9,
                'candidatesTokenCount': 4,
              },
            },
          ],
          [
            {
              'candidates': [
                {
                  'content': {
                    'role': 'model',
                    'parts': [
                      {'text': 'Sunny.'},
                    ],
                  },
                  'finishReason': 'STOP',
                },
              ],
            },
          ],
        ]);
        service.dio.httpClientAdapter = adapter;
        final text = <String>[];

        final outcome =
            await ToolCoordinator(service: service, tools: [_weatherTool]).run(
              MessagesContext([
                ChatMessage(content: 'Weather in Oulu?', role: 'user'),
              ]),
              model: 'gemini-3-flash',
              onEvent: (event) {
                if (event.type == ToolRunEventType.assistantText &&
                    event.turn == null) {
                  text.add(event.text!);
                }
              },
            );

        expect(outcome.failure, isNull);
        expect(outcome.finalText, 'Sunny.');
        expect(text.join(), 'Checking Sunny.');
        final first = adapter.requests.first;
        expect(
          first.path,
          '/models/gemini-3-flash:streamGenerateContent?alt=sse',
        );
        expect(first.headers['x-goog-api-key'], 'secret');
        final followUp = adapter.requests[1].data as Map;
        final contents = followUp['contents'] as List;
        final modelParts = (contents[1] as Map)['parts'] as List;
        expect((modelParts.last as Map)['thoughtSignature'], 'SIG');
        expect(((contents[2] as Map)['parts'] as List).single, {
          'functionResponse': {
            'name': 'weather',
            'response': {'result': 'Sunny in Oulu'},
          },
        });
      },
    );
  });

  group('Bedrock', () {
    test('claims whole tool turns, not streamed or forced ones', () {
      final capabilities = BedrockService(apiKey: 'k').toolCapabilities;
      expect(capabilities.nonStreamingToolCalls, isTrue);
      expect(capabilities.toolResultContinuation, isTrue);
      expect(capabilities.streamingToolCalls, isFalse);
      expect(capabilities.forcedToolChoice, isFalse);
    });

    test('builds Converse messages with tool use and results', () {
      final payload = BedrockService(apiKey: 'k').buildToolRequestPayload(
        model: 'anthropic.claude',
        tools: [_weather],
        messages: [
          ChatMessage(content: 'Be brief.', role: 'system'),
          ChatMessage(content: 'Weather?', role: 'user'),
          ChatMessage(
            content: '',
            role: 'assistant',
            toolCalls: [
              ToolCall(
                id: 'tu-1',
                name: 'weather',
                arguments: {'city': 'Oulu'},
              ),
            ],
          ),
          ChatMessage.toolResult(toolCallId: 'tu-1', content: 'Rain'),
          ChatMessage(content: 'And tomorrow?', role: 'user'),
        ],
      );

      expect(payload['system'], [
        {'text': 'Be brief.'},
      ]);
      expect(payload['messages'], [
        {
          'role': 'user',
          'content': [
            {'text': 'Weather?'},
          ],
        },
        {
          'role': 'assistant',
          'content': [
            {
              'toolUse': {
                'toolUseId': 'tu-1',
                'name': 'weather',
                'input': {'city': 'Oulu'},
              },
            },
          ],
        },
        {
          // The result and the next question share one user message.
          'role': 'user',
          'content': [
            {
              'toolResult': {
                'toolUseId': 'tu-1',
                'content': [
                  {'text': 'Rain'},
                ],
                'status': 'success',
              },
            },
            {'text': 'And tomorrow?'},
          ],
        },
      ]);
      final config = payload['toolConfig'] as Map;
      expect(((config['tools'] as List).single as Map)['toolSpec'], {
        'name': 'weather',
        'description': 'Weather for a city.',
        'inputSchema': {'json': _weather.inputSchema},
      });
      expect(config['toolChoice'], {'auto': <String, dynamic>{}});
    });

    test('the plain request keeps the system prompt out of the messages', () {
      final payload = BedrockService(apiKey: 'k').buildRequestPayload(
        messages: [
          ChatMessage(content: 'Be brief.', role: 'system'),
          ChatMessage(content: 'Hi', role: 'user'),
        ],
        model: 'm',
        temperature: 0.5,
        maxTokens: 10,
        stream: false,
      );
      expect(payload['system'], [
        {'text': 'Be brief.'},
      ]);
      expect((payload['messages'] as List).single, {
        'role': 'user',
        'content': [
          {'text': 'Hi'},
        ],
      });
    });

    test('runs a tool loop through Converse', () async {
      final service = BedrockService(apiKey: 'k');
      final adapter = _Adapter([
        {
          'output': {
            'message': {
              'role': 'assistant',
              'content': [
                {'text': 'Checking.'},
                {
                  'toolUse': {
                    'toolUseId': 'tu-1',
                    'name': 'weather',
                    'input': {'city': 'Oulu'},
                  },
                },
              ],
            },
          },
          'stopReason': 'tool_use',
          'usage': {'inputTokens': 20, 'outputTokens': 8},
        },
        {
          'output': {
            'message': {
              'role': 'assistant',
              'content': [
                {'text': 'Sunny.'},
              ],
            },
          },
          'stopReason': 'end_turn',
        },
      ]);
      service.dio.httpClientAdapter = adapter;

      final outcome =
          await ToolCoordinator(service: service, tools: [_weatherTool]).run(
            MessagesContext([ChatMessage(content: 'Weather?', role: 'user')]),
            model: 'anthropic.claude',
          );

      expect(outcome.failure, isNull);
      expect(outcome.finalText, 'Sunny.');
      expect(adapter.requests.first.path, '/model/anthropic.claude/converse');
      final followUp = adapter.requests[1].data as Map;
      final last = (followUp['messages'] as List).last as Map;
      expect(last['role'], 'user');
      expect(((last['content'] as List).single as Map)['toolResult'], {
        'toolUseId': 'tu-1',
        'content': [
          {'text': 'Sunny in Oulu'},
        ],
        'status': 'success',
      });
    });
  });

  test('a call signature survives JSON', () {
    final call = ToolCall(
      id: 'a',
      name: 'weather',
      arguments: {'city': 'Oulu'},
      signature: 'SIG',
    );
    expect(ToolCall.fromJson(call.toJson()), call);
    expect(ToolCall.fromJson(call.toJson()).signature, 'SIG');
    expect(
      ToolCall(id: 'a', name: 'b', arguments: {}).toJson(),
      isNot(contains('signature')),
    );
  });
}
