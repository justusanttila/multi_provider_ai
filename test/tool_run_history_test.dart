import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:multi_provider_ai/multi_provider_ai.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Answers each request with the next step: a turn, or an error thrown.
class _StepService implements AiService, ToolCapabilitiesProvider {
  _StepService(this.steps);

  final List<Object> steps;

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
    final step = steps.removeAt(0);
    if (step is ToolTurn) return step;
    throw step;
  }
}

ToolDefinition _definition() => ToolDefinition(
  name: 'save',
  description: 'Saves',
  inputSchema: const {
    'type': 'object',
    'properties': {
      'note': {'type': 'string'},
    },
  },
);

ToolCoordinator _coordinator(
  AiService service, {
  String? historyType,
  String? historyRef,
  bool terminal = true,
}) => ToolCoordinator(
  service: service,
  tools: [
    RegisteredTool(
      definition: _definition(),
      terminalOnSuccess: terminal,
      handler: (call, {cancelToken}) async =>
          ToolResult(toolCallId: call.id, content: 'ok'),
    ),
  ],
  historyType: historyType,
  historyRef: historyRef,
);

/// Streams some text, then is stopped before the turn completes.
class _StoppedStreamService extends BaseStreamingAiService {
  _StoppedStreamService()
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
  }) async {
    await onText('The knight drew his sword and stepped into the dark hall, ');
    await onText('listening for any sound beyond the heavy oak door.');
    throw DioException(
      requestOptions: RequestOptions(),
      type: DioExceptionType.cancel,
    );
  }
}

final _context = MessagesContext([
  ChatMessage(content: 'Write the summary of this chapter', role: 'user'),
]);

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('a run records the provider-reported usage of every round', () async {
    final service = _StepService([
      ToolTurn(
        toolCalls: [
          ToolCall(id: 'a', name: 'save', arguments: {'note': 'x'}),
        ],
        inputTokens: 100,
        outputTokens: 20,
      ),
      ToolTurn(text: 'Done', inputTokens: 150, outputTokens: 30),
    ]);

    await _coordinator(
      service,
      historyType: 'next_chapter_summary',
      historyRef: 't1:summary',
      terminal: false,
    ).run(_context, model: 'test');

    final history = await TokenHistoryService.getHistory();
    expect(history, hasLength(1));
    expect(history.single.type, 'next_chapter_summary');
    expect(history.single.ref, 't1:summary');
    expect(history.single.inTokens.tokens, 250);
    expect(history.single.outTokens.tokens, 50);
  });

  test('a cancelled run still records the input it sent', () async {
    final service = _StepService([
      DioException(
        requestOptions: RequestOptions(),
        type: DioExceptionType.cancel,
      ),
    ]);

    final outcome = await _coordinator(
      service,
      historyType: 'send',
    ).run(_context, model: 'test');

    expect(outcome.cancelled, isTrue);
    final history = await TokenHistoryService.getHistory();
    expect(history, hasLength(1));
    expect(history.single.inTokens.tokens, greaterThan(0));
    expect(history.single.outTokens.tokens, 0);
  });

  test('missing provider usage falls back to counting tokens', () async {
    final service = _StepService([
      ToolTurn(
        toolCalls: [
          ToolCall(id: 'a', name: 'save', arguments: {'note': 'x'}),
        ],
      ),
    ]);

    await _coordinator(
      service,
      historyType: 'send',
    ).run(_context, model: 'test');

    final history = await TokenHistoryService.getHistory();
    expect(history.single.inTokens.tokens, greaterThan(0));
    expect(history.single.outTokens.tokens, greaterThan(0));
  });

  test('without a history type nothing is recorded', () async {
    final service = _StepService([
      ToolTurn(text: 'Done', inputTokens: 10, outputTokens: 2),
    ]);

    await _coordinator(service).run(_context, model: 'test');

    expect(await TokenHistoryService.getHistory(), isEmpty);
  });

  test('a stopped stream records the text it had already shown', () async {
    final outcome = await _coordinator(
      _StoppedStreamService(),
      historyType: 'send',
    ).run(_context, model: 'test');

    expect(outcome.cancelled, isTrue);
    final history = await TokenHistoryService.getHistory();
    expect(history, hasLength(1));
    expect(history.single.inTokens.tokens, greaterThan(0));
    expect(history.single.outTokens.tokens, greaterThan(10));
  });
}
