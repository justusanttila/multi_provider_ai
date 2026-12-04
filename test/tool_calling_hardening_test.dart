import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:multi_provider_ai/multi_provider_ai.dart';

class _ScriptedService implements AiService, ToolCapabilitiesProvider {
  _ScriptedService(this.turns, {List<ToolFailure> failures = const []})
    : failures = [...failures];

  final List<ToolTurn> turns;

  /// Thrown, in order, by the first requests before any [turns] are returned.
  final List<ToolFailure> failures;
  final List<List<ChatMessage>> requests = [];

  @override
  ToolCapabilities get toolCapabilities => ToolCapabilities.openAiCompatible;

  @override
  bool get supportsTools => true;

  @override
  Future<List<String>> fetchModels() async => const [];

  @override
  Future<String> generateText(
    AIContextResult context, {
    required String model,
    CancelToken? cancelToken,
    String type = 'unknown',
  }) async => '';

  @override
  Stream<StreamingChunk> generateTextStream(
    AIContextResult context, {
    required String model,
    double temperature = .6,
    int maxTokens = 4096,
    int maxContext = 32768,
    CancelToken? cancelToken,
    String type = 'unknown',
  }) => const Stream.empty();

  @override
  Future<ToolTurn> generateToolTurn(
    AIContextResult context, {
    required String model,
    required List<ToolDefinition> tools,
    CancelToken? cancelToken,
    String type = 'unknown',
  }) async {
    requests.add(List<ChatMessage>.from((context as MessagesContext).messages));
    if (failures.isNotEmpty) throw failures.removeAt(0);
    return turns.removeAt(0);
  }
}

/// Answers each request with the next step: a turn, or a failure thrown.
class _SequenceService extends _ScriptedService {
  _SequenceService(this.steps) : super(const []);

  final List<Object> steps;

  @override
  Future<ToolTurn> generateToolTurn(
    AIContextResult context, {
    required String model,
    required List<ToolDefinition> tools,
    CancelToken? cancelToken,
    String type = 'unknown',
  }) async {
    requests.add(List<ChatMessage>.from((context as MessagesContext).messages));
    final step = steps.removeAt(0);
    if (step is ToolFailure) throw step;
    return step as ToolTurn;
  }
}

class _FailingToolService implements AiService, ToolCapabilitiesProvider {
  _FailingToolService(this.error);

  final DioException error;

  @override
  ToolCapabilities get toolCapabilities => ToolCapabilities.openAiCompatible;

  @override
  bool get supportsTools => true;

  @override
  Future<List<String>> fetchModels() async => const [];

  @override
  Future<String> generateText(
    AIContextResult context, {
    required String model,
    CancelToken? cancelToken,
    String type = 'unknown',
  }) async => '';

  @override
  Stream<StreamingChunk> generateTextStream(
    AIContextResult context, {
    required String model,
    double temperature = .6,
    int maxTokens = 4096,
    int maxContext = 32768,
    CancelToken? cancelToken,
    String type = 'unknown',
  }) => const Stream.empty();

  @override
  Future<ToolTurn> generateToolTurn(
    AIContextResult context, {
    required String model,
    required List<ToolDefinition> tools,
    CancelToken? cancelToken,
    String type = 'unknown',
  }) async => throw error;
}

class _StreamingScriptedService extends BaseStreamingAiService {
  _StreamingScriptedService()
    : super(Dio(BaseOptions(baseUrl: 'https://example.invalid')));

  var turn = 0;

  @override
  ToolCapabilities get toolCapabilities =>
      ToolCapabilities.openAiCompatibleStreaming;

  @override
  Map<String, dynamic> buildRequestPayload({
    required List<ChatMessage> messages,
    required String model,
    required double temperature,
    required int maxTokens,
    required bool stream,
  }) => const {};

  @override
  Future<ToolTurn> generateToolTurnStreamWithOptions(
    AIContextResult context, {
    required String model,
    required List<ToolDefinition> tools,
    required FutureOr<void> Function(String text) onText,
    FutureOr<void> Function(String text)? onThinking,
    FutureOr<void> Function()? onToolCallStarted,
    FutureOr<void> Function(int characters)? onToolArguments,
    FutureOr<void> Function(ToolArgumentsDelta delta)? onToolArgumentsDelta,
    CancelToken? cancelToken,
    ToolChoice toolChoice = const ToolChoice.auto(),
    double temperature = 0.6,
    int maxTokens = 4096,
  }) async {
    turn++;
    if (turn == 1) {
      await onThinking?.call('Considering the options');
      await onText('Before the card.');
      await onToolCallStarted?.call();
      await onToolArgumentsDelta?.call(
        const ToolArgumentsDelta(
          callIndex: 0,
          toolName: 'weather',
          text: '{"city":',
        ),
      );
      await onToolArgumentsDelta?.call(
        const ToolArgumentsDelta(callIndex: 0, text: '"Helsinki"}'),
      );
      return ToolTurn(
        text: 'Before the card.',
        toolCalls: [
          ToolCall(
            id: 'streamed-card',
            name: 'weather',
            arguments: {'city': 'Helsinki'},
          ),
        ],
      );
    }
    await onText('After the card.');
    return ToolTurn(text: 'After the card.');
  }
}

class _StreamingFallbackService extends BaseStreamingAiService {
  _StreamingFallbackService()
    : super(Dio(BaseOptions(baseUrl: 'https://example.invalid')));

  @override
  ToolCapabilities get toolCapabilities =>
      ToolCapabilities.openAiCompatibleStreaming;

  @override
  Map<String, dynamic> buildRequestPayload({
    required List<ChatMessage> messages,
    required String model,
    required double temperature,
    required int maxTokens,
    required bool stream,
  }) => const {};

  @override
  Future<ToolTurn> generateToolTurnStreamWithOptions(
    AIContextResult context, {
    required String model,
    required List<ToolDefinition> tools,
    required FutureOr<void> Function(String text) onText,
    FutureOr<void> Function(String text)? onThinking,
    FutureOr<void> Function()? onToolCallStarted,
    FutureOr<void> Function(int characters)? onToolArguments,
    FutureOr<void> Function(ToolArgumentsDelta delta)? onToolArgumentsDelta,
    CancelToken? cancelToken,
    ToolChoice toolChoice = const ToolChoice.auto(),
    double temperature = 0.6,
    int maxTokens = 4096,
  }) async => throw const MalformedProviderResponseFailure(
    'Endpoint did not return SSE tool deltas.',
  );

  @override
  Future<ToolTurn> generateToolTurnWithOptions(
    AIContextResult context, {
    required String model,
    required List<ToolDefinition> tools,
    CancelToken? cancelToken,
    ToolChoice toolChoice = const ToolChoice.auto(),
    double temperature = 0.6,
    int maxTokens = 4096,
  }) async => ToolTurn(text: 'Fallback response');
}

void main() {
  final schema = <String, dynamic>{
    'type': 'object',
    'required': ['city'],
    'properties': {
      'city': {'type': 'string'},
      'options': {
        'type': 'array',
        'items': {'type': 'string'},
      },
    },
    'additionalProperties': false,
  };

  ToolDefinition definition() => ToolDefinition(
    name: 'weather',
    description: 'Gets weather',
    inputSchema: schema,
  );

  test(
    'coordinator retries empty provider turns with a corrective prompt',
    () async {
      final service = _ScriptedService([
        ToolTurn(stopReason: 'stop', outputTokens: 8192),
        ToolTurn(),
        ToolTurn(
          toolCalls: [
            ToolCall(
              id: 'save',
              name: 'weather',
              arguments: {'city': 'Helsinki'},
            ),
          ],
        ),
      ]);
      final coordinator = ToolCoordinator(
        service: service,
        tools: [
          RegisteredTool(
            definition: definition(),
            terminalOnSuccess: true,
            handler: (call, {cancelToken}) async =>
                ToolResult(toolCallId: call.id, content: 'saved'),
          ),
        ],
        options: const ToolRunOptions(maxRounds: 3, maxEmptyTurnRetries: 2),
      );

      final outcome = await coordinator.run(
        MessagesContext([ChatMessage(content: 'Weather?', role: 'user')]),
        model: 'test',
      );

      expect(outcome.isComplete, isTrue);
      expect(outcome.rounds, 3);
      expect(service.requests, hasLength(3));
      expect(
        service.requests[1].last.content,
        allOf(contains('previous response was empty'), contains('weather')),
      );
    },
  );

  test(
    'truncated tool arguments are retried with a note to the model',
    () async {
      const truncated = MalformedToolArgumentsFailure(
        'The response hit the output token limit.',
        context: {
          'tool': 'weather',
          'stopReason': 'length',
          'arguments': '{"ci',
        },
      );
      final service = _ScriptedService(
        [
          ToolTurn(
            toolCalls: [
              ToolCall(id: 'c1', name: 'weather', arguments: {'city': 'Oslo'}),
            ],
          ),
        ],
        failures: [truncated],
      );
      final events = <ToolRunEvent>[];
      final coordinator = ToolCoordinator(
        service: service,
        tools: [
          RegisteredTool(
            definition: definition(),
            terminalOnSuccess: true,
            handler: (call, {cancelToken}) async =>
                ToolResult(toolCallId: call.id, content: 'sunny'),
          ),
        ],
        options: const ToolRunOptions(
          maxRounds: 3,
          maxInvalidArgumentRetries: 1,
        ),
      );

      final outcome = await coordinator.run(
        MessagesContext([ChatMessage(content: 'Weather?', role: 'user')]),
        model: 'test',
        onEvent: events.add,
      );

      expect(outcome.isComplete, isTrue);
      expect(service.requests, hasLength(2));
      expect(
        service.requests[1].last.content,
        allOf(
          contains('weather call was discarded'),
          contains('ran out of output tokens'),
        ),
      );
      final retry = events.singleWhere(
        (event) => event.type == ToolRunEventType.toolCallRetry,
      );
      expect(retry.failure!.context['arguments'], '{"ci');
    },
  );

  test('invalid tool arguments fail once retries are exhausted', () async {
    const invalid = MalformedToolArgumentsFailure(
      'Streamed weather arguments are not valid JSON.',
      context: {'tool': 'weather', 'stopReason': 'tool_calls'},
    );
    final service = _ScriptedService(const [], failures: [invalid, invalid]);
    final coordinator = ToolCoordinator(
      service: service,
      tools: [
        RegisteredTool(
          definition: definition(),
          handler: (call, {cancelToken}) async =>
              ToolResult(toolCallId: call.id, content: 'unused'),
        ),
      ],
      options: const ToolRunOptions(maxRounds: 4, maxInvalidArgumentRetries: 1),
    );

    final outcome = await coordinator.run(
      MessagesContext([ChatMessage(content: 'Weather?', role: 'user')]),
      model: 'test',
    );

    expect(outcome.failure, same(invalid));
    expect(service.requests, hasLength(2));
    expect(
      service.requests[1].last.content,
      contains('not a valid JSON object'),
    );
  });

  test(
    'a usable turn gives later invalid arguments their retries again',
    () async {
      const invalid = MalformedToolArgumentsFailure(
        'Streamed weather arguments are not valid JSON.',
        context: {'tool': 'weather', 'stopReason': 'tool_calls'},
      );
      ToolTurn call(String id) => ToolTurn(
        toolCalls: [
          ToolCall(id: id, name: 'weather', arguments: {'city': 'Oslo'}),
        ],
      );
      final service = _SequenceService([
        invalid,
        call('c1'),
        invalid,
        call('c2'),
        ToolTurn(text: 'Done'),
      ]);
      final outcome =
          await ToolCoordinator(
            service: service,
            tools: [
              RegisteredTool(
                definition: definition(),
                handler: (call, {cancelToken}) async =>
                    ToolResult(toolCallId: call.id, content: 'sunny'),
              ),
            ],
            options: const ToolRunOptions(
              maxRounds: 8,
              maxInvalidArgumentRetries: 1,
            ),
          ).run(
            MessagesContext([ChatMessage(content: 'Weather?', role: 'user')]),
            model: 'test',
          );

      expect(outcome.failure, isNull);
      expect(outcome.finalText, 'Done');
    },
  );

  test('exhausted empty turns include provider diagnostics', () async {
    final service = _ScriptedService([
      ToolTurn(),
      ToolTurn(),
      ToolTurn(stopReason: 'length', inputTokens: 24000, outputTokens: 8192),
    ]);
    final coordinator = ToolCoordinator(
      service: service,
      tools: [
        RegisteredTool(
          definition: definition(),
          handler: (call, {cancelToken}) async =>
              ToolResult(toolCallId: call.id, content: 'unused'),
        ),
      ],
      options: const ToolRunOptions(maxRounds: 3, maxEmptyTurnRetries: 2),
    );

    final outcome = await coordinator.run(
      MessagesContext([ChatMessage(content: 'Weather?', role: 'user')]),
      model: 'test',
    );

    expect(outcome.failure, isA<MalformedProviderResponseFailure>());
    expect(
      outcome.failure!.message,
      allOf(
        contains('3 successful responses'),
        contains('stop reason: length'),
        contains('output tokens: 8192'),
        contains('hidden reasoning'),
      ),
    );
    expect(outcome.failure!.context, {
      'attempts': '3',
      'stopReason': 'length',
      'inputTokens': '24000',
      'outputTokens': '8192',
      'expectedTools': 'weather',
    });
  });

  test('provider rejection includes safe HTTP diagnostics', () async {
    final request = RequestOptions(path: '/chat/completions');
    final service = _FailingToolService(
      DioException(
        requestOptions: request,
        type: DioExceptionType.badResponse,
        response: Response<dynamic>(
          requestOptions: request,
          statusCode: 400,
          data: {
            'error': {
              'code': 'unsupported_parameter',
              'message': 'tool_choice is not supported by this endpoint',
            },
          },
        ),
      ),
    );

    final outcome = await ToolCoordinator(service: service, tools: const [])
        .run(
          MessagesContext([ChatMessage(content: 'Hi', role: 'user')]),
          model: 'test',
        );

    expect(
      outcome.failure?.message,
      'Tool request failed (HTTP 400): '
      'tool_choice is not supported by this endpoint.',
    );
    expect(outcome.failure?.context, {
      'reason': 'badResponse',
      'statusCode': '400',
      'providerCode': 'unsupported_parameter',
      'providerMessage': 'tool_choice is not supported by this endpoint',
    });
  });

  test('tool values round-trip and defend nested input maps', () {
    final input = <String, dynamic>{
      'city': 'Helsinki',
      'options': <dynamic>['brief'],
    };
    final call = ToolCall(id: 'call-1', name: 'weather', arguments: input);
    input['city'] = 'Oslo';
    (input['options'] as List).add('detailed');
    expect(call.arguments, {
      'city': 'Helsinki',
      'options': ['brief'],
    });
    expect(ToolCall.fromJson(call.toJson()), call);
    expect(ToolDefinition.fromJson(definition().toJson()), definition());
    expect(
      ToolResult.fromJson(
        ToolResult(toolCallId: 'call-1', content: '{"ok":true}').toJson(),
      ).toolCallId,
      'call-1',
    );
    expect(
      ToolTurn.fromJson(
        ToolTurn(
          text: 'Working',
          toolCalls: [call],
          stopReason: 'tool_calls',
          inputTokens: 120,
          outputTokens: 30,
        ).toJson(),
      ),
      isA<ToolTurn>()
          .having((turn) => turn.toolCalls, 'toolCalls', [call])
          .having((turn) => turn.inputTokens, 'inputTokens', 120)
          .having((turn) => turn.outputTokens, 'outputTokens', 30),
    );
  });

  test('chat messages preserve tool calls and legacy payloads still load', () {
    final message = ChatMessage(
      content: 'I will look that up.',
      role: MessageRole.assistant,
      toolCalls: [
        ToolCall(
          id: 'call-1',
          name: 'weather',
          arguments: {'city': 'Helsinki'},
        ),
      ],
      timestamp: DateTime.utc(2026),
    );
    final restored = ChatMessage.fromJson(message.toJson());
    expect(restored.toolCalls.single.arguments, {'city': 'Helsinki'});
    final legacy = ChatMessage.fromJson({
      'id': 1,
      'content': 'old',
      'role': 'user',
      'timestamp': DateTime.utc(2025).toIso8601String(),
    });
    expect(legacy.toolCalls, isEmpty);
  });

  test(
    'OpenAI codec serializes historical arguments as JSON and parses strictly',
    () {
      final service = OpenAIService(apiKey: 'test');
      final payload = service.buildToolRequestPayload(
        model: 'test',
        tools: [definition()],
        messages: [
          ChatMessage(
            content: '',
            role: MessageRole.assistant,
            toolCalls: [
              ToolCall(
                id: 'call-1',
                name: 'weather',
                arguments: {'city': 'Helsinki'},
              ),
            ],
          ),
          ChatMessage.toolResult(toolCallId: 'call-1', content: '{"temp":15}'),
        ],
        toolChoice: const ToolChoice.named('weather'),
      );
      final assistant = (payload['messages'] as List)[0] as Map;
      expect(
        (assistant['tool_calls'] as List).single['function']['arguments'],
        '{"city":"Helsinki"}',
      );
      expect((payload['messages'] as List)[1]['tool_call_id'], 'call-1');
      expect(payload['tool_choice'], {
        'type': 'function',
        'function': {'name': 'weather'},
      });
      expect(
        () => service.parseToolTurn({
          'choices': [
            {
              'message': {
                'tool_calls': [
                  {
                    'id': 'x',
                    'function': {'name': 'weather', 'arguments': '{bad'},
                  },
                ],
              },
            },
          ],
        }),
        throwsA(isA<MalformedToolArgumentsFailure>()),
      );
      expect(
        () => service.parseToolTurn({
          'choices': [
            {
              'finish_reason': 42,
              'message': {'content': 'done'},
            },
          ],
        }),
        throwsA(isA<MalformedProviderResponseFailure>()),
      );
      final turn = service.parseToolTurn({
        'choices': [
          {
            'finish_reason': 'stop',
            'message': {'content': 'done'},
          },
        ],
        'usage': {'prompt_tokens': 321, 'completion_tokens': 45},
      });
      expect(turn.inputTokens, 321);
      expect(turn.outputTokens, 45);
    },
  );

  test('Anthropic forces the named tool and leaves auto as the default', () {
    final service = AnthropicService(apiKey: 'test');
    expect(service.toolCapabilities.forcedToolChoice, isTrue);
    Map<String, dynamic> payloadFor(ToolChoice choice) =>
        service.buildToolRequestPayload(
          model: 'claude-opus-4-8',
          tools: [definition()],
          toolChoice: choice,
          messages: [ChatMessage(content: 'Hi', role: MessageRole.user)],
        );
    expect(payloadFor(const ToolChoice.named('weather'))['tool_choice'], {
      'type': 'tool',
      'name': 'weather',
    });
    expect(payloadFor(const ToolChoice.required())['tool_choice'], {
      'type': 'any',
    });
    expect(payloadFor(const ToolChoice.none())['tool_choice'], {
      'type': 'none',
    });
    expect(
      payloadFor(const ToolChoice.auto()).containsKey('tool_choice'),
      isFalse,
    );
  });

  test('Anthropic sends auto to models that reject forced choice', () {
    final service = AnthropicService(apiKey: 'test');
    for (final model in [
      'claude-opus-5-5',
      'claude-sonnet-5-5',
      'claude-fable-5-1',
      'claude-fable-5-2',
      'claude-mythos-5-2',
    ]) {
      final payload = service.buildToolRequestPayload(
        model: model,
        tools: [definition()],
        toolChoice: const ToolChoice.named('weather'),
        messages: [ChatMessage(content: 'Hi', role: MessageRole.user)],
      );
      expect(payload.containsKey('tool_choice'), isFalse, reason: model);
      expect(buildAnthropicToolChoice(const ToolChoice.none(), model: model), {
        'type': 'none',
      }, reason: model);
    }
    for (final model in [
      'claude-opus-5',
      'claude-opus-4-8',
      'claude-sonnet-5',
      'claude-sonnet-4-6',
      'claude-haiku-5-5',
      'claude-fable-5',
      'claude-3-5-sonnet-20241022',
      'claude-opus-4-5-20251101',
    ]) {
      expect(
        anthropicModelRejectsForcedToolChoice(model),
        isFalse,
        reason: model,
      );
    }
  });

  test('Anthropic codec preserves native tool-use and tool-result blocks', () {
    final service = AnthropicService(apiKey: 'test');
    final payload = service.buildToolRequestPayload(
      model: 'claude-test',
      tools: [definition()],
      messages: [
        ChatMessage(content: 'System', role: MessageRole.system),
        ChatMessage(
          content: '',
          role: MessageRole.assistant,
          toolCalls: [
            ToolCall(
              id: 'tool-1',
              name: 'weather',
              arguments: {'city': 'Helsinki'},
            ),
          ],
        ),
        ChatMessage.toolResult(
          toolCallId: 'tool-1',
          content: '15 C',
          isError: true,
        ),
      ],
    );
    expect(payload['system'], 'System');
    final messages = payload['messages'] as List;
    expect(messages[0]['content'].single, {
      'type': 'tool_use',
      'id': 'tool-1',
      'name': 'weather',
      'input': {'city': 'Helsinki'},
    });
    expect(messages[1]['content'].single, {
      'type': 'tool_result',
      'tool_use_id': 'tool-1',
      'content': '15 C',
      'is_error': true,
    });
    final turn = service.parseToolTurn({
      'content': [
        {'type': 'text', 'text': 'done'},
      ],
      'stop_reason': 'end_turn',
      'usage': {'input_tokens': 210, 'output_tokens': 18},
    });
    expect(turn.inputTokens, 210);
    expect(turn.outputTokens, 18);
  });

  test(
    'coordinator validates calls, pauses mutating tools, and resumes only approved calls',
    () async {
      final service = _ScriptedService([
        ToolTurn(
          toolCalls: [
            ToolCall(
              id: 'call-1',
              name: 'weather',
              arguments: {'city': 'Helsinki'},
            ),
          ],
        ),
        ToolTurn(text: 'It is 15 C.', stopReason: 'stop'),
      ]);
      var executions = 0;
      final coordinator = ToolCoordinator(
        service: service,
        tools: [
          RegisteredTool(
            definition: definition(),
            policy: ToolExecutionPolicy.requiresApproval,
            handler: (call, {cancelToken}) async {
              executions++;
              return ToolResult(toolCallId: call.id, content: '15 C');
            },
          ),
        ],
      );
      final paused = await coordinator.run(
        MessagesContext([
          ChatMessage(content: 'Weather?', role: MessageRole.user),
        ]),
        model: 'test',
      );
      expect(paused.isPaused, isTrue);
      expect(executions, 0);
      final done = await coordinator.resume(
        paused,
        model: 'test',
        approvedCallIds: {'call-1'},
      );
      expect(executions, 1);
      expect(done.finalText, 'It is 15 C.');
      expect(service.requests[1].last.toolCallId, 'call-1');
    },
  );

  test(
    'resume without continueRun closes the batch without asking the model',
    () async {
      final service = _ScriptedService([
        ToolTurn(
          toolCalls: [
            ToolCall(
              id: 'call-1',
              name: 'weather',
              arguments: {'city': 'Helsinki'},
            ),
          ],
        ),
      ]);
      var executions = 0;
      final coordinator = ToolCoordinator(
        service: service,
        tools: [
          RegisteredTool(
            definition: definition(),
            policy: ToolExecutionPolicy.requiresApproval,
            handler: (call, {cancelToken}) async {
              executions++;
              return ToolResult(toolCallId: call.id, content: '15 C');
            },
          ),
        ],
      );
      final paused = await coordinator.run(
        MessagesContext([
          ChatMessage(content: 'Weather?', role: MessageRole.user),
        ]),
        model: 'test',
      );
      final closed = await coordinator.resume(
        paused,
        model: 'test',
        approvedCallIds: const {},
        rejectedCallResults: {
          'call-1': ToolResult(
            toolCallId: 'call-1',
            content: 'Left unanswered.',
            isError: true,
          ),
        },
        continueRun: false,
      );
      expect(executions, 0);
      expect(service.requests, hasLength(1));
      expect(closed.isPaused, isFalse);
      expect(closed.stopReason, 'resolved');
      expect(closed.messages.last.toolCallId, 'call-1');
      expect(closed.messages.last.content, 'Left unanswered.');
    },
  );

  test(
    'coordinator returns schema failures without invoking a handler',
    () async {
      final service = _ScriptedService([
        ToolTurn(
          toolCalls: [
            ToolCall(
              id: 'call-1',
              name: 'weather',
              arguments: {'unexpected': true},
            ),
          ],
        ),
        ToolTurn(text: 'okay'),
      ]);
      var executions = 0;
      final coordinator = ToolCoordinator(
        service: service,
        tools: [
          RegisteredTool(
            definition: definition(),
            handler: (call, {cancelToken}) async {
              executions++;
              return ToolResult(toolCallId: call.id, content: 'never');
            },
          ),
        ],
      );
      final outcome = await coordinator.run(
        MessagesContext([
          ChatMessage(content: 'Weather?', role: MessageRole.user),
        ]),
        model: 'test',
      );
      expect(executions, 0);
      expect(outcome.finalText, 'okay');
      expect(service.requests[1].last.toolResultIsError, isTrue);
    },
  );

  test(
    'successful terminal tool ends run without another model turn',
    () async {
      final service = _ScriptedService([
        ToolTurn(
          toolCalls: [
            ToolCall(
              id: 'save',
              name: 'weather',
              arguments: {'city': 'Helsinki'},
            ),
          ],
        ),
      ]);
      final coordinator = ToolCoordinator(
        service: service,
        tools: [
          RegisteredTool(
            definition: definition(),
            terminalOnSuccess: true,
            handler: (call, {cancelToken}) async =>
                ToolResult(toolCallId: call.id, content: 'saved'),
          ),
        ],
      );

      final outcome = await coordinator.run(
        MessagesContext([ChatMessage(content: 'Weather?', role: 'user')]),
        model: 'test',
      );

      expect(outcome.isComplete, isTrue);
      expect(outcome.stopReason, 'terminal_tool');
      expect(outcome.rounds, 1);
      expect(outcome.callsUsed, 1);
      expect(service.requests, hasLength(1));
      expect(outcome.messages.last.role, MessageRole.tool);
    },
  );

  test(
    'mixed automatic and approval calls persist and return ordered results',
    () async {
      final service = _ScriptedService([
        ToolTurn(
          toolCalls: [
            ToolCall(
              id: 'read',
              name: 'read_scene',
              arguments: {'city': 'Helsinki'},
            ),
            ToolCall(
              id: 'write',
              name: 'write_scene',
              arguments: {'city': 'Helsinki'},
            ),
          ],
        ),
        ToolTurn(text: 'Done.'),
      ]);
      final executed = <String>[];
      ToolDefinition tool(String name) =>
          ToolDefinition(name: name, description: name, inputSchema: schema);
      final coordinator = ToolCoordinator(
        service: service,
        tools: [
          RegisteredTool(
            definition: tool('read_scene'),
            handler: (call, {cancelToken}) async {
              executed.add(call.id);
              return ToolResult(toolCallId: call.id, content: 'read result');
            },
          ),
          RegisteredTool(
            definition: tool('write_scene'),
            policy: ToolExecutionPolicy.requiresApproval,
            handler: (call, {cancelToken}) async {
              executed.add(call.id);
              return ToolResult(toolCallId: call.id, content: 'write result');
            },
          ),
        ],
      );
      final paused = await coordinator.run(
        MessagesContext([ChatMessage(content: 'Update it', role: 'user')]),
        model: 'test',
      );
      expect(executed, ['read']);
      expect(paused.pendingCalls.map((item) => item.call.id), [
        'read',
        'write',
      ]);
      final restored = ToolRunOutcome.fromJson(paused.toJson());
      final done = await coordinator.resume(
        restored,
        model: 'test',
        approvedCallIds: const {},
      );
      expect(executed, ['read']);
      expect(done.finalText, 'Done.');
      final results = service.requests[1]
          .where((message) => message.role == 'tool')
          .toList();
      expect(results.map((message) => message.toolCallId), ['read', 'write']);
      expect(results.last.toolResultIsError, isTrue);
    },
  );

  test(
    'timed-out approved mutation requires reconciliation and is never retried',
    () async {
      final service = _ScriptedService([
        ToolTurn(
          toolCalls: [
            ToolCall(
              id: 'write',
              name: 'write_scene',
              arguments: {'city': 'Helsinki'},
            ),
          ],
        ),
        ToolTurn(text: 'Reconciled.'),
      ]);
      final completion = Completer<ToolResult>();
      var executions = 0;
      final coordinator = ToolCoordinator(
        service: service,
        options: const ToolRunOptions(
          handlerTimeout: Duration(milliseconds: 1),
        ),
        tools: [
          RegisteredTool(
            definition: ToolDefinition(
              name: 'write_scene',
              description: 'write',
              inputSchema: schema,
            ),
            policy: ToolExecutionPolicy.requiresApproval,
            handler: (call, {cancelToken}) {
              executions++;
              return completion.future;
            },
          ),
        ],
      );
      final paused = await coordinator.run(
        MessagesContext([ChatMessage(content: 'Update it', role: 'user')]),
        model: 'test',
      );
      final uncertain = await coordinator.resume(
        paused,
        model: 'test',
        approvedCallIds: {'write'},
      );
      expect(uncertain.requiresReconciliation, isTrue);
      expect(executions, 1);
      final stillPaused = await coordinator.resume(
        uncertain,
        model: 'test',
        approvedCallIds: {'write'},
      );
      expect(stillPaused.requiresReconciliation, isTrue);
      expect(executions, 1);
      completion.complete(ToolResult(toolCallId: 'write', content: 'late'));
      final done = await coordinator.resume(
        uncertain,
        model: 'test',
        approvedCallIds: const {},
        reconciledResults: {
          'write': ToolResult(toolCallId: 'write', content: 'confirmed'),
        },
      );
      expect(done.finalText, 'Reconciled.');
      expect(executions, 1);
    },
  );

  test('call budget is scoped to a run, not supplied history', () async {
    final service = _ScriptedService([
      ToolTurn(
        toolCalls: [
          ToolCall(id: 'new', name: 'weather', arguments: {'city': 'Helsinki'}),
        ],
      ),
      ToolTurn(text: 'Fresh result'),
    ]);
    final coordinator = ToolCoordinator(
      service: service,
      options: const ToolRunOptions(maxTotalCalls: 1),
      tools: [
        RegisteredTool(
          definition: definition(),
          handler: (call, {cancelToken}) async =>
              ToolResult(toolCallId: call.id, content: 'fresh'),
        ),
      ],
    );
    final history = [
      ChatMessage(
        content: '',
        role: 'assistant',
        toolCalls: [
          ToolCall(id: 'old', name: 'weather', arguments: {'city': 'Helsinki'}),
        ],
      ),
      ChatMessage.toolResult(toolCallId: 'old', content: 'old result'),
      ChatMessage(content: 'Try again', role: 'user'),
    ];
    final outcome = await coordinator.run(
      MessagesContext(history),
      model: 'test',
    );
    expect(outcome.finalText, 'Fresh result');
    expect(outcome.callsUsed, 1);
  });

  test('assistant-text events include renderable text and turn data', () async {
    final service = _ScriptedService([
      ToolTurn(
        text: 'Hello',
        stopReason: 'stop',
        inputTokens: 25,
        outputTokens: 4,
      ),
    ]);
    final events = <ToolRunEvent>[];
    final outcome = await ToolCoordinator(service: service, tools: const [])
        .run(
          MessagesContext([ChatMessage(content: 'Hi', role: 'user')]),
          model: 'test',
          onEvent: events.add,
        );
    final event = events.singleWhere(
      (value) => value.type == ToolRunEventType.assistantText,
    );
    expect(event.text, 'Hello');
    expect(
      event.turn,
      ToolTurn(
        text: 'Hello',
        stopReason: 'stop',
        inputTokens: 25,
        outputTokens: 4,
      ),
    );
    final modelTurn = events.singleWhere(
      (value) => value.type == ToolRunEventType.modelTurn,
    );
    expect(modelTurn.turn?.inputTokens, 25);
    expect(modelTurn.turn?.outputTokens, 4);
    expect(outcome.finalText, 'Hello');
  });

  test(
    'streamed tool turns expose thinking and prose before tool execution',
    () async {
      final events = <ToolRunEvent>[];
      final outcome =
          await ToolCoordinator(
            service: _StreamingScriptedService(),
            tools: [
              RegisteredTool(
                definition: definition(),
                handler: (call, {cancelToken}) async =>
                    ToolResult(toolCallId: call.id, content: 'Sunny'),
              ),
            ],
          ).run(
            MessagesContext([ChatMessage(content: 'Plan it', role: 'user')]),
            model: 'test',
            onEvent: events.add,
          );

      final thinkingIndex = events.indexWhere(
        (event) => event.type == ToolRunEventType.assistantThinking,
      );
      final firstTextIndex = events.indexWhere(
        (event) =>
            event.type == ToolRunEventType.assistantText && event.turn == null,
      );
      final proposedIndex = events.indexWhere(
        (event) => event.type == ToolRunEventType.proposedCall,
      );
      final toolStreamingIndex = events.indexWhere(
        (event) => event.type == ToolRunEventType.toolCallStreaming,
      );

      expect(thinkingIndex, greaterThanOrEqualTo(0));
      expect(firstTextIndex, greaterThan(thinkingIndex));
      expect(toolStreamingIndex, greaterThan(firstTextIndex));
      expect(proposedIndex, greaterThan(toolStreamingIndex));
      expect(outcome.finalText, 'After the card.');
    },
  );

  test(
    'non-streaming fallback is exposed while the provider is running',
    () async {
      final events = <ToolRunEvent>[];

      final outcome =
          await ToolCoordinator(
            service: _StreamingFallbackService(),
            tools: const [],
          ).run(
            MessagesContext([ChatMessage(content: 'Plan it', role: 'user')]),
            model: 'test',
            onEvent: events.add,
          );

      final pendingIndex = events.indexWhere(
        (event) => event.type == ToolRunEventType.toolCallFallback,
      );
      final completedTextIndex = events.indexWhere(
        (event) =>
            event.type == ToolRunEventType.assistantText && event.turn != null,
      );
      expect(pendingIndex, greaterThanOrEqualTo(0));
      expect(completedTextIndex, greaterThan(pendingIndex));
      expect(outcome.finalText, 'Fallback response');
    },
  );

  test('value-object hashing is independent of JSON map insertion order', () {
    final first = ToolCall(
      id: '1',
      name: 'tool',
      arguments: {
        'a': 1,
        'b': {'c': true},
      },
    );
    final second = ToolCall(
      id: '1',
      name: 'tool',
      arguments: {
        'b': {'c': true},
        'a': 1,
      },
    );
    expect(first, second);
    expect(first.hashCode, second.hashCode);
  });

  test(
    'legacy supportsTools services expose only conservative capabilities',
    () {
      final capabilities = MockAiService().toolCapabilities;
      expect(capabilities.nonStreamingToolCalls, isTrue);
      expect(capabilities.toolResultContinuation, isFalse);
      expect(capabilities.parallelToolCalls, isFalse);
      expect(capabilities.forcedToolChoice, isFalse);
    },
  );

  test(
    'cancellation stops a request before dispatch and stops a cooperative handler',
    () async {
      final requestService = _ScriptedService([ToolTurn(text: 'never')]);
      final cancelled = CancelToken()..cancel('test');
      final requestOutcome =
          await ToolCoordinator(service: requestService, tools: const []).run(
            MessagesContext([ChatMessage(content: 'Hi', role: 'user')]),
            model: 'test',
            cancelToken: cancelled,
          );
      expect(requestOutcome.cancelled, isTrue);
      expect(requestService.requests, isEmpty);

      final handlerService = _ScriptedService([
        ToolTurn(
          toolCalls: [
            ToolCall(
              id: 'cancel',
              name: 'weather',
              arguments: {'city': 'Helsinki'},
            ),
          ],
        ),
      ]);
      final handlerToken = CancelToken();
      final handlerOutcome =
          await ToolCoordinator(
            service: handlerService,
            tools: [
              RegisteredTool(
                definition: definition(),
                handler: (call, {cancelToken}) async {
                  cancelToken!.cancel('handler cancelled');
                  throw StateError('cancelled cooperatively');
                },
              ),
            ],
          ).run(
            MessagesContext([ChatMessage(content: 'Hi', role: 'user')]),
            model: 'test',
            cancelToken: handlerToken,
          );
      expect(handlerOutcome.cancelled, isTrue);
    },
  );

  test('handler failures and configured call limits are recoverable', () async {
    final handlerService = _ScriptedService([
      ToolTurn(
        toolCalls: [
          ToolCall(
            id: 'fail',
            name: 'weather',
            arguments: {'city': 'Helsinki'},
          ),
        ],
      ),
      ToolTurn(text: 'Model saw the error'),
    ]);
    final recovered =
        await ToolCoordinator(
          service: handlerService,
          tools: [
            RegisteredTool(
              definition: definition(),
              handler: (call, {cancelToken}) async => throw StateError('boom'),
            ),
          ],
        ).run(
          MessagesContext([ChatMessage(content: 'Hi', role: 'user')]),
          model: 'test',
        );
    expect(recovered.finalText, 'Model saw the error');
    expect(handlerService.requests[1].last.toolResultIsError, isTrue);

    final actionableService = _ScriptedService([
      ToolTurn(
        toolCalls: [
          ToolCall(
            id: 'invalid-alias',
            name: 'weather',
            arguments: {'city': 'Helsinki'},
          ),
        ],
      ),
      ToolTurn(text: 'Corrected the call'),
    ]);
    await ToolCoordinator(
      service: actionableService,
      tools: [
        RegisteredTool(
          definition: definition(),
          handler: (call, {cancelToken}) async =>
              throw const ToolHandlerFailure('Unknown scene alias s9.'),
        ),
      ],
    ).run(
      MessagesContext([ChatMessage(content: 'Hi', role: 'user')]),
      model: 'test',
    );
    expect(
      actionableService.requests[1].last.content,
      'Unknown scene alias s9.',
    );
    expect(actionableService.requests[1].last.toolResultIsError, isTrue);

    final limitService = _ScriptedService([
      ToolTurn(
        toolCalls: [
          ToolCall(id: 'one', name: 'weather', arguments: {'city': 'Helsinki'}),
          ToolCall(id: 'two', name: 'weather', arguments: {'city': 'Helsinki'}),
        ],
      ),
      ToolTurn(text: 'Called them one at a time'),
    ]);
    final limited =
        await ToolCoordinator(
          service: limitService,
          options: const ToolRunOptions(maxCallsPerTurn: 1),
          tools: [
            RegisteredTool(
              definition: definition(),
              handler: (call, {cancelToken}) async =>
                  ToolResult(toolCallId: call.id, content: 'unused'),
            ),
          ],
        ).run(
          MessagesContext([ChatMessage(content: 'Hi', role: 'user')]),
          model: 'test',
        );
    // The call past the limit is answered with an error, and the run goes
    // on so the model can call it again.
    expect(limited.failure, isNull);
    expect(limited.finalText, 'Called them one at a time');
    final results = limitService.requests[1].where(
      (message) => message.role == 'tool',
    );
    expect(results.firstWhere((m) => m.toolCallId == 'one').content, 'unused');
    final refused = results.firstWhere((m) => m.toolCallId == 'two');
    expect(refused.toolResultIsError, isTrue);
    expect(refused.content, contains('at most 1'));
  });

  test(
    'cancelled multi-mutation batches preserve completed and uncertain states',
    () async {
      final service = _ScriptedService([
        ToolTurn(
          toolCalls: [
            ToolCall(
              id: 'one',
              name: 'write_scene',
              arguments: {'city': 'Helsinki'},
            ),
            ToolCall(
              id: 'two',
              name: 'write_scene',
              arguments: {'city': 'Helsinki'},
            ),
          ],
        ),
        ToolTurn(text: 'Reconciled'),
      ]);
      final token = CancelToken();
      final coordinator = ToolCoordinator(
        service: service,
        options: const ToolRunOptions(parallelExecution: false),
        tools: [
          RegisteredTool(
            definition: ToolDefinition(
              name: 'write_scene',
              description: 'write',
              inputSchema: schema,
            ),
            policy: ToolExecutionPolicy.requiresApproval,
            handler: (call, {cancelToken}) async {
              if (call.id == 'two') cancelToken!.cancel('after first mutation');
              return ToolResult(toolCallId: call.id, content: call.id);
            },
          ),
        ],
      );
      final paused = await coordinator.run(
        MessagesContext([ChatMessage(content: 'Update', role: 'user')]),
        model: 'test',
        cancelToken: token,
      );
      final cancelled = await coordinator.resume(
        paused,
        model: 'test',
        approvedCallIds: {'one', 'two'},
        cancelToken: token,
      );
      expect(cancelled.cancelled, isTrue);
      expect(cancelled.pendingCalls.map((item) => item.state), [
        ToolCallExecutionState.completed,
        ToolCallExecutionState.uncertain,
      ]);
      final restored = ToolRunOutcome.fromJson(cancelled.toJson());
      expect(restored.cancelled, isTrue);
      final done = await coordinator.resume(
        restored,
        model: 'test',
        approvedCallIds: const {},
        reconciledResults: {
          'two': ToolResult(toolCallId: 'two', content: 'confirmed'),
        },
      );
      expect(done.finalText, 'Reconciled');
    },
  );

  test(
    'failure outcomes round-trip and malformed persisted states are rejected',
    () {
      final original = ToolRunOutcome(
        messages: [ChatMessage(content: 'Hi', role: 'user')],
        failure: const ToolHandlerFailure(
          'safe failure',
          context: {'tool': 'write_scene'},
        ),
        rounds: 2,
        callsUsed: 3,
      );
      final restored = ToolRunOutcome.fromJson(original.toJson());
      expect(restored.failure, isA<ToolHandlerFailure>());
      expect(restored.failure!.message, 'safe failure');
      expect(restored.failure!.context, {'tool': 'write_scene'});
      expect(original.toJson()['failure'], {
        'type': 'tool_handler',
        'message': 'safe failure',
        'context': {'tool': 'write_scene'},
      });
      expect(
        ToolFailureCodec.fromJson({
          'type': 'ToolHandlerFailure',
          'message': 'legacy failure',
        }),
        isA<ToolHandlerFailure>(),
      );
      expect(
        () => ToolRunOutcome.fromJson({
          'messages': [],
          'pendingCalls': [
            {
              'call': ToolCall(
                id: 'x',
                name: 'weather',
                arguments: {'city': 'Helsinki'},
              ).toJson(),
              'state': 'completed',
            },
          ],
        }),
        throwsA(isA<ToolFormatException>()),
      );
    },
  );

  test('unsupported schema types are rejected during registration', () {
    expect(
      () => ToolCoordinator(
        service: _ScriptedService(const []),
        tools: [
          RegisteredTool(
            definition: ToolDefinition(
              name: 'bad',
              description: 'bad',
              inputSchema: {'type': 'date'},
            ),
            handler: (call, {cancelToken}) async =>
                ToolResult(toolCallId: call.id, content: ''),
          ),
        ],
      ),
      throwsA(isA<InvalidToolDefinitionFailure>()),
    );
  });

  test(
    'malformed supported schema keywords are rejected during registration',
    () {
      for (final schema in <Map<String, dynamic>>[
        {'type': 'object', 'enum': 'not-a-list'},
        {'type': 'object', 'enum': []},
        {
          'type': 'object',
          'enum': [
            {'city': 'Helsinki'},
            {'city': 'Helsinki'},
          ],
        },
        {'type': 'object', 'minimum': 'not-a-number'},
        {'type': 'object', 'minItems': -1},
        {'type': 'object', 'minLength': 1.5},
        {'type': 'object', 'minimum': 2, 'maximum': 1},
      ]) {
        expect(
          () => ToolCoordinator(
            service: _ScriptedService(const []),
            tools: [
              RegisteredTool(
                definition: ToolDefinition(
                  name: 'bad_schema',
                  description: 'bad',
                  inputSchema: schema,
                ),
                handler: (call, {cancelToken}) async =>
                    ToolResult(toolCallId: call.id, content: ''),
              ),
            ],
          ),
          throwsA(isA<InvalidToolDefinitionFailure>()),
        );
      }
    },
  );

  test(
    'event listener errors do not change a successful mutation result',
    () async {
      final service = _ScriptedService([
        ToolTurn(
          toolCalls: [
            ToolCall(
              id: 'write',
              name: 'write_scene',
              arguments: {'city': 'Helsinki'},
            ),
          ],
        ),
        ToolTurn(text: 'Saved.'),
      ]);
      final coordinator = ToolCoordinator(
        service: service,
        tools: [
          RegisteredTool(
            definition: ToolDefinition(
              name: 'write_scene',
              description: 'write',
              inputSchema: schema,
            ),
            handler: (call, {cancelToken}) async =>
                ToolResult(toolCallId: call.id, content: 'saved'),
          ),
        ],
      );
      final outcome = await coordinator.run(
        MessagesContext([ChatMessage(content: 'Update', role: 'user')]),
        model: 'test',
        onEvent: (event) {
          if (event.type == ToolRunEventType.result) {
            throw StateError('broken observer');
          }
        },
      );
      expect(outcome.finalText, 'Saved.');
      final result = service.requests[1].last;
      expect(result.toolResultIsError, isFalse);
      expect(result.content, 'saved');
    },
  );

  test(
    'cancellation from an execution event does not start a mutation',
    () async {
      final service = _ScriptedService([
        ToolTurn(
          toolCalls: [
            ToolCall(
              id: 'write',
              name: 'write_scene',
              arguments: {'city': 'Helsinki'},
            ),
          ],
        ),
      ]);
      var executions = 0;
      final coordinator = ToolCoordinator(
        service: service,
        tools: [
          RegisteredTool(
            definition: ToolDefinition(
              name: 'write_scene',
              description: 'write',
              inputSchema: schema,
            ),
            policy: ToolExecutionPolicy.requiresApproval,
            handler: (call, {cancelToken}) async {
              executions++;
              return ToolResult(toolCallId: call.id, content: 'saved');
            },
          ),
        ],
      );
      final paused = await coordinator.run(
        MessagesContext([ChatMessage(content: 'Update', role: 'user')]),
        model: 'test',
      );
      final token = CancelToken();
      final cancelled = await coordinator.resume(
        paused,
        model: 'test',
        approvedCallIds: {'write'},
        cancelToken: token,
        onEvent: (event) {
          if (event.type == ToolRunEventType.executing) token.cancel();
        },
      );
      expect(executions, 0);
      expect(cancelled.cancelled, isTrue);
      expect(
        cancelled.pendingCalls.single.state,
        ToolCallExecutionState.completed,
      );
      expect(cancelled.pendingCalls.single.result!.isError, isTrue);
    },
  );

  test('JSON Schema integer accepts finite integral doubles', () {
    ToolValidator.validateCall(
      ToolCall(id: 'integer', name: 'integer_tool', arguments: {'count': 1.0}),
      ToolDefinition(
        name: 'integer_tool',
        description: 'integer',
        inputSchema: {
          'type': 'object',
          'properties': {
            'count': {'type': 'integer'},
          },
        },
      ),
      maxArgumentBytes: 1024,
      maxNestingDepth: 8,
      maxCollectionSize: 8,
    );
  });

  test('tool payloads reject non-finite numbers', () {
    for (final value in [
      double.nan,
      double.infinity,
      double.negativeInfinity,
    ]) {
      expect(
        () => ToolCall(
          id: 'non-finite',
          name: 'tool',
          arguments: {'value': value},
        ),
        throwsA(isA<ToolFormatException>()),
      );
      expect(
        () => ToolResult(
          toolCallId: 'non-finite',
          content: 'result',
          metadata: {'value': value},
        ),
        throwsA(isA<ToolFormatException>()),
      );
    }
  });

  test('streamed tool arguments reach the coordinator\'s listener', () async {
    final deltas = <ToolArgumentsDelta>[];
    await ToolCoordinator(
      service: _StreamingScriptedService(),
      tools: [
        RegisteredTool(
          definition: definition(),
          handler: (call, {cancelToken}) async =>
              ToolResult(toolCallId: call.id, content: 'Sunny'),
        ),
      ],
      onToolArgumentsDelta: deltas.add,
    ).run(
      MessagesContext([ChatMessage(content: 'Plan it', role: 'user')]),
      model: 'test',
    );

    expect(deltas.map((delta) => delta.text).join(), '{"city":"Helsinki"}');
    expect(deltas.first.toolName, 'weather');
  });
}
