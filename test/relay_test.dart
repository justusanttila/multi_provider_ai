import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:multi_provider_ai/multi_provider_ai.dart';

/// A local provider whose answers each test sets, and which keeps what it
/// was asked.
class _Local implements AiService {
  List<StreamingChunk> chunks = [];
  String text = '';
  ToolTurn turn = ToolTurn();
  List<String> models = [];
  Object? error;

  /// When set, the stream waits on it after its first chunk.
  Completer<void>? hold;

  final contexts = <AIContextResult>[];
  final modelsAsked = <String>[];
  List<ToolDefinition>? tools;
  double? temperature;
  int? maxTokens;
  String? type;
  CancelToken? cancelToken;

  @override
  bool get supportsTools => true;

  void _record(
    AIContextResult context,
    String model,
    CancelToken? cancelToken,
    String type,
  ) {
    contexts.add(context);
    modelsAsked.add(model);
    this.cancelToken = cancelToken;
    this.type = type;
    if (error case final error?) throw error;
  }

  @override
  Future<String> generateText(
    AIContextResult context, {
    required String model,
    CancelToken? cancelToken,
    String type = 'unknown',
  }) async {
    _record(context, model, cancelToken, type);
    return text;
  }

  @override
  Stream<StreamingChunk> generateTextStream(
    AIContextResult context, {
    required String model,
    double temperature = 0.6,
    int maxTokens = 4096,
    int maxContext = 32768,
    CancelToken? cancelToken,
    String type = 'unknown',
  }) async* {
    _record(context, model, cancelToken, type);
    this.temperature = temperature;
    this.maxTokens = maxTokens;
    for (final (i, chunk) in chunks.indexed) {
      yield chunk;
      if (i == 0 && hold != null) await hold!.future;
    }
  }

  @override
  Future<ToolTurn> generateToolTurn(
    AIContextResult context, {
    required String model,
    required List<ToolDefinition> tools,
    CancelToken? cancelToken,
    String type = 'unknown',
  }) async {
    _record(context, model, cancelToken, type);
    this.tools = tools;
    return turn;
  }

  @override
  Future<List<String>> fetchModels() async {
    if (error case final error?) throw error;
    return models;
  }
}

/// Carries requests to a [RelayHost] in memory, through JSON text both ways
/// as a real channel would, and keeps the requests it sent.
class _Wire implements RelayLink {
  _Wire(this.host);

  final RelayHost host;
  final sent = <Map<String, Object?>>[];

  @override
  Stream<RelayEvent> exchange(RelayRequest request) {
    final json = _overWire(request.toJson());
    sent.add(json);
    return host
        .handleJson(json)
        .map((event) => RelayEvent.fromJson(_overWire(event)));
  }
}

Map<String, Object?> _overWire(Map<String, Object?> json) =>
    jsonDecode(jsonEncode(json)) as Map<String, Object?>;

void main() {
  late _Local local;
  late _Wire wire;
  late RelayAiService relay;

  setUp(() {
    local = _Local();
    wire = _Wire(RelayHost(local));
    relay = RelayAiService(wire);
  });

  final context = MessagesContext([
    ChatMessage(role: 'system', content: 'Be brief.'),
    ChatMessage(id: 7, chapterId: 3, role: 'user', content: 'Hello'),
  ]);

  test(
    'a streamed reply arrives chunk by chunk, thinking and usage too',
    () async {
      local.chunks = [
        StreamingChunk.thinking('Hmm'),
        StreamingChunk.text('Hi'),
        StreamingChunk.text(' there'),
        StreamingChunk.usage(promptTokens: 12, completionTokens: 3),
      ];

      final chunks = await relay
          .generateTextStream(
            context,
            model: 'llama3',
            temperature: 0.2,
            maxTokens: 100,
            type: 'chat',
          )
          .toList();

      expect(
        [for (final c in chunks) c.type],
        [ChunkType.thinking, ChunkType.text, ChunkType.text, ChunkType.usage],
      );
      expect(chunks[0].thinkingContent, 'Hmm');
      expect(chunks[1].textContent, 'Hi');
      expect(chunks[2].textContent, ' there');
      expect(chunks[3].usageInfo?.promptTokens, 12);
      expect(chunks[3].usageInfo?.completionTokens, 3);
      expect(local.modelsAsked, ['llama3']);
      expect(local.temperature, 0.2);
      expect(local.maxTokens, 100);
      expect(local.type, 'chat');
      final messages = (local.contexts.single as MessagesContext).messages;
      expect(
        [for (final m in messages) (m.role, m.content)],
        [('system', 'Be brief.'), ('user', 'Hello')],
      );
    },
  );

  test('only what a provider reads leaves the device', () async {
    local.text = 'ok';
    await relay.generateText(context, model: 'llama3');

    final message = (wire.sent.single['messages'] as List)[1] as Map;
    expect(message, {'role': 'user', 'content': 'Hello'});
  });

  test('a whole reply comes back as text', () async {
    local.text = 'Hi there';
    expect(await relay.generateText(context, model: 'llama3'), 'Hi there');
  });

  test('a tool turn carries its tools there and its calls back', () async {
    final tool = ToolDefinition(
      name: 'look_up',
      description: 'Looks a word up',
      inputSchema: {
        'type': 'object',
        'properties': {
          'word': {'type': 'string'},
        },
      },
    );
    local.turn = ToolTurn(
      text: 'Let me check.',
      toolCalls: [
        ToolCall(id: 'call_1', name: 'look_up', arguments: {'word': 'sly'}),
      ],
      stopReason: 'tool_use',
      inputTokens: 40,
      outputTokens: 9,
    );
    final withResult = MessagesContext([
      ...context.messages,
      ChatMessage(
        role: 'assistant',
        content: '',
        toolCalls: [
          ToolCall(id: 'call_0', name: 'look_up', arguments: {'word': 'a'}),
        ],
      ),
      ChatMessage(
        role: 'tool',
        content: 'not found',
        toolCallId: 'call_0',
        toolResultIsError: true,
      ),
    ]);

    final turn = await relay.generateToolTurn(
      withResult,
      model: 'qwen',
      tools: [tool],
    );

    expect(turn, local.turn);
    expect(local.tools, hasLength(1));
    expect(local.tools!.single.name, 'look_up');
    final sent = (local.contexts.single as MessagesContext).messages;
    expect(sent[2].toolCalls.single.id, 'call_0');
    expect(sent[3].toolCallId, 'call_0');
    expect(sent[3].toolResultIsError, isTrue);
  });

  test('the host lists its local models', () async {
    local.models = ['llama3', 'qwen'];
    expect(await relay.fetchModels(), ['llama3', 'qwen']);
    expect(wire.sent.single.keys, unorderedEquals(['v', 'id', 'kind']));
  });

  group('a streamed tool turn', () {
    late _Streaming streaming;

    setUp(() {
      streaming = _Streaming();
      final host = RelayHost(streaming);
      wire = _Wire(host);
      relay = RelayAiService(
        wire,
        toolCapabilities: ToolCapabilities.fromJson(
          host.toolCapabilities.toJson(),
        ),
      );
    });

    test('is announced by a host whose server streams turns', () {
      expect(relay.toolCapabilities.streamingToolCalls, isTrue);
    });

    test('shows its text as the host writes it, then its calls', () async {
      final shown = <String>[];
      var started = 0;
      final turn = await relay.generateToolTurnStreamWithOptions(
        context,
        model: 'qwen',
        tools: [_lookUp],
        temperature: 0.3,
        maxTokens: 200,
        onText: shown.add,
        onThinking: (thinking) => shown.add('($thinking)'),
        onToolCallStarted: () => started++,
      );

      expect(shown, ['(Hmm)', 'Let me', ' check.']);
      expect(started, 1);
      expect(turn.toolCalls.single.arguments, {'word': 'sly'});
      expect(wire.sent.single['kind'], 'toolTurnStream');
      expect(streaming.temperature, 0.3);
      expect(streaming.maxTokens, 200);
    });

    test('streams through the coordinator a chunk at a time', () async {
      streaming.turn = ToolTurn(text: 'Let me check.');
      final events = <ToolRunEvent>[];
      final outcome = await ToolCoordinator(
        service: relay,
        tools: [
          RegisteredTool(
            definition: _lookUp,
            handler: (call, {cancelToken}) async =>
                ToolResult(toolCallId: call.id, content: 'sly: cunning'),
          ),
        ],
      ).run(context, model: 'qwen', onEvent: events.add);

      expect(outcome.finalText, 'Let me check.');
      expect(
        [
          for (final event in events)
            if (event.type == ToolRunEventType.assistantText &&
                event.turn == null)
              event.text,
        ],
        ['Let me', ' check.'],
      );
      expect(
        events.map((event) => event.type),
        isNot(contains(ToolRunEventType.toolCallPending)),
      );
    });

    test('fails as a RelayException when the host does', () async {
      streaming.error = StateError('llama.cpp went away');
      await expectLater(
        relay.generateToolTurnStreamWithOptions(
          context,
          model: 'qwen',
          tools: [_lookUp],
          onText: (_) {},
        ),
        throwsA(
          isA<RelayException>().having(
            (e) => e.message,
            'message',
            contains('llama.cpp went away'),
          ),
        ),
      );
    });

    test('that stops before its turn is an error', () async {
      final relay = RelayAiService(_Cut());
      await expectLater(
        relay.generateToolTurnStreamWithOptions(
          context,
          model: 'qwen',
          tools: [_lookUp],
          onText: (_) {},
        ),
        throwsA(isA<RelayException>()),
      );
    });
  });

  test('the host announces what its provider does with tools, '
      'less streamed calls', () {
    final host = RelayHost(
      _Capable(ToolCapabilities.openAiCompatibleStreaming),
    );
    final announced = ToolCapabilities.fromJson(host.toolCapabilities.toJson());
    expect(announced.toJson(), {
      ...ToolCapabilities.openAiCompatibleStreaming.toJson(),
      'streamingToolCalls': false,
    });
    expect(
      RelayHost(local).toolCapabilities.toJson(),
      ToolCapabilities.legacySupportsTools.toJson(),
    );
    expect(
      ToolCapabilities.fromJson('nonsense').toJson(),
      ToolCapabilities.none.toJson(),
    );
  });

  test('a failure on the host arrives as a RelayException', () async {
    local.error = DioException(
      requestOptions: RequestOptions(),
      type: DioExceptionType.connectionError,
      message: 'Ollama is not running',
    );

    await expectLater(
      relay.generateText(context, model: 'llama3'),
      throwsA(
        isA<RelayException>().having(
          (e) => e.message,
          'message',
          'Ollama is not running',
        ),
      ),
    );
    await expectLater(
      relay.generateTextStream(context, model: 'llama3').toList(),
      throwsA(isA<RelayException>()),
    );
  });

  test('a request of another protocol version is refused by id', () async {
    final events = await RelayHost(
      local,
    ).handleJson({'v': 2, 'id': 'abc', 'kind': 'text'}).toList();

    final event = RelayEvent.fromJson(_overWire(events.single));
    expect(event, isA<RelayError>());
    expect(event.requestId, 'abc');
    expect((event as RelayError).message, contains('version 2'));
    expect(local.contexts, isEmpty);
  });

  test('a request without an id is dropped', () async {
    expect(await RelayHost(local).handleJson({'v': 1}).toList(), isEmpty);
  });

  test('an event of another protocol version is not misread', () {
    expect(
      () => RelayEvent.fromJson({'v': 2, 'id': 'abc', 'kind': 'text'}),
      throwsA(isA<RelayFormatException>()),
    );
  });

  test('a stream that stops without its end is an error', () async {
    final relay = RelayAiService(_Cut());
    await expectLater(
      relay.generateTextStream(context, model: 'llama3').toList(),
      throwsA(isA<RelayException>()),
    );
  });

  test('cancelling stops the local model and ends the stream', () async {
    local.chunks = [StreamingChunk.text('Hi'), StreamingChunk.text(' there')];
    local.hold = Completer();
    final cancelToken = CancelToken();

    final chunks = <StreamingChunk>[];
    final done = relay
        .generateTextStream(context, model: 'llama3', cancelToken: cancelToken)
        .listen(chunks.add)
        .asFuture<void>();
    await pumpEventQueue();
    expect([for (final c in chunks) c.textContent], ['Hi']);

    cancelToken.cancel('stop');
    await done;
    await pumpEventQueue();
    expect(local.cancelToken?.isCancelled, isTrue);
    expect(chunks, hasLength(1));
  });

  test('a cancelled whole reply throws as other providers do', () async {
    final cancelToken = CancelToken()..cancel('stop');
    await expectLater(
      relay.generateText(context, model: 'llama3', cancelToken: cancelToken),
      throwsA(
        isA<DioException>().having(
          (e) => e.type,
          'type',
          DioExceptionType.cancel,
        ),
      ),
    );
  });

  test('every request has its own id', () async {
    local.text = 'ok';
    await relay.generateText(context, model: 'llama3');
    await relay.generateText(context, model: 'llama3');
    final ids = [for (final json in wire.sent) json['id'] as String];
    expect(ids[0], hasLength(32));
    expect(ids[0], isNot(ids[1]));
  });

  test('a whole tool turn keeps the temperature and length it asked '
      'for', () async {
    final streaming = _Streaming();
    final relay = RelayAiService(_Wire(RelayHost(streaming)));
    await relay.generateToolTurnWithOptions(
      MessagesContext([ChatMessage(role: 'user', content: 'Hi')]),
      model: 'llama3',
      tools: [_lookUp],
      temperature: 0.1,
      maxTokens: 12000,
    );
    expect(streaming.temperature, 0.1);
    expect(streaming.maxTokens, 12000);
  });
}

/// A link whose host vanishes after the first chunk.
class _Cut implements RelayLink {
  @override
  Stream<RelayEvent> exchange(RelayRequest request) =>
      Stream.value(RelayChunk(request.id, StreamingChunk.text('Hi')));
}

final _lookUp = ToolDefinition(
  name: 'look_up',
  description: 'Looks a word up',
  inputSchema: {
    'type': 'object',
    'properties': {
      'word': {'type': 'string'},
    },
  },
);

/// A local provider that streams its tool turns, as a llama.cpp server does.
class _Streaming extends _Local
    implements ToolCapabilitiesProvider, StreamingToolTurns {
  _Streaming() {
    turn = ToolTurn(
      text: 'Let me check.',
      toolCalls: [
        ToolCall(id: 'call_1', name: 'look_up', arguments: {'word': 'sly'}),
      ],
    );
  }

  @override
  ToolCapabilities get toolCapabilities =>
      ToolCapabilities.openAiCompatibleStreaming;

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
    _record(context, model, cancelToken, 'tool_turn');
    this.temperature = temperature;
    this.maxTokens = maxTokens;
    await onThinking?.call('Hmm');
    await onText('Let me');
    await onText(' check.');
    if (turn.toolCalls.isNotEmpty) await onToolCallStarted?.call();
    return turn;
  }

  @override
  Future<ToolTurn> generateToolTurnWithOptions(
    AIContextResult context, {
    required String model,
    required List<ToolDefinition> tools,
    CancelToken? cancelToken,
    ToolChoice toolChoice = const ToolChoice.auto(),
    double temperature = 0.6,
    int maxTokens = 4096,
  }) {
    this.temperature = temperature;
    this.maxTokens = maxTokens;
    return generateToolTurn(context, model: model, tools: tools);
  }
}

class _Capable extends _Local implements ToolCapabilitiesProvider {
  _Capable(this.toolCapabilities);

  @override
  final ToolCapabilities toolCapabilities;
}
