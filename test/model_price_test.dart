import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:multi_provider_ai/multi_provider_ai.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Answers every request with [body], as the provider would send it.
class _Answers implements HttpClientAdapter {
  _Answers(this.body, {this.type = 'application/json'});

  final String body;
  final String type;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<List<int>>? requestStream,
    Future<void>? cancelFuture,
  ) async => ResponseBody.fromString(
    body,
    200,
    headers: {
      'content-type': [type],
    },
  );

  @override
  void close({bool force = false}) {}
}

BaseStreamingAiService _service(ApiBackend backend, HttpClientAdapter answers) {
  final service =
      AiServiceFactory.createService(backend: backend, apiKey: 'key')
          as BaseStreamingAiService;
  service.dio.httpClientAdapter = answers;
  return service;
}

String _sse(List<Map<String, Object?>> events) => [
  for (final event in events) 'data: ${jsonEncode(event)}\n\n',
  'data: [DONE]\n\n',
].join();

/// A short answer whose last event is [last], as Venice and OpenRouter
/// stream it.
_Answers _stream(Map<String, Object?> last) => _Answers(
  _sse([
    {
      'choices': [
        {
          'delta': {'content': 'Hello'},
          'finish_reason': 'stop',
        },
      ],
      'usage': null,
    },
    {'choices': <Object>[], ...last},
  ]),
  type: 'text/event-stream',
);

const _usage = {'prompt_tokens': 1576, 'completion_tokens': 20};
final _question = MessagesContext([ChatMessage(role: 'user', content: 'Hi')]);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await ModelPrices.clear();
  });

  test('OpenRouter prices are per token, as text', () {
    final price = ModelPrice.fromOpenRouter({
      'id': 'moonshotai/kimi-k3.2-flash',
      'pricing': {
        'prompt': '0.0000003',
        'completion': '0.0000012',
        'input_cache_read': '0.000000006',
      },
    })!;
    expect(price.input, 0.3);
    expect(price.output, 1.2);
    expect(price.cachedInput, 0.006);
    expect(price.inputText, r'$0.30');
    expect(price.outputText, r'$1.20');
  });

  test('a price that changes with the hour is a range, and one for long '
      'prompts is left out', () {
    Map<String, Object?> model(Map<String, Object?> other) => {
      'pricing': {
        'prompt': '0.00000015',
        'completion': '0.0000006',
        'overrides': [
          {'prompt': '0.0000003', 'completion': '0.0000012', ...other},
        ],
      },
    };
    final hours = ModelPrice.fromOpenRouter(
      model({'utc_start': 100, 'utc_end': 400}),
    )!;
    expect(hours.inputText, r'$0.15–0.30');
    expect(hours.outputText, r'$0.60–1.20');
    final long = ModelPrice.fromOpenRouter(
      model({'min_prompt_tokens': 272000}),
    )!;
    expect(long.inputText, r'$0.15');
  });

  test('a router has no price of its own, and a free model costs nothing', () {
    ModelPrice? read(String price) => ModelPrice.fromOpenRouter({
      'pricing': {'prompt': price, 'completion': price},
    });
    expect(read('-1'), isNull);
    expect(read('0')!.isFree, isTrue);
    expect(ModelPrice.fromOpenRouter({'id': 'no-pricing'}), isNull);
  });

  test('small amounts keep the digits that count', () {
    expect(formatUsd(15), r'$15');
    expect(formatUsd(2.5), r'$2.50');
    expect(formatUsd(0.12), r'$0.12');
    expect(formatUsd(0.0375), r'$0.0375');
    expect(formatUsd(0.00019632), r'$0.000196');
    expect(formatUsd(0), r'$0');
  });

  test('fetching the models brings their prices, which outlive a '
      'restart', () async {
    final venice = _service(
      ApiBackend.venice,
      _Answers(
        jsonEncode({
          'data': [
            {
              'id': 'google-gemma-4-31b-it',
              'model_spec': {
                'pricing': {
                  'input': {'usd': 0.12, 'diem': 0.12},
                  'cache_input': {'usd': 0.05, 'diem': 0.05},
                  'output': {'usd': 0.36, 'diem': 0.36},
                },
              },
            },
            {'id': 'unpriced', 'model_spec': <String, Object>{}},
          ],
        }),
      ),
    );
    expect(await venice.fetchModels(), ['google-gemma-4-31b-it', 'unpriced']);
    final price = ModelPrices.of(ApiBackend.venice, 'google-gemma-4-31b-it')!;
    expect(price.inputText, r'$0.12');
    expect(price.outputText, r'$0.36');
    expect(price.cachedInput, 0.05);
    expect(ModelPrices.of(ApiBackend.venice, 'unpriced'), isNull);
    expect(
      ModelPrices.of(ApiBackend.openrouter, 'google-gemma-4-31b-it'),
      isNull,
    );

    // Only what was kept is left after a restart.
    final kept = (await SharedPreferences.getInstance()).getString(
      'model_prices',
    )!;
    await ModelPrices.clear();
    SharedPreferences.setMockInitialValues({'model_prices': kept});
    expect(ModelPrices.of(ApiBackend.venice, 'google-gemma-4-31b-it'), isNull);
    await ModelPrices.load();
    expect(
      ModelPrices.of(ApiBackend.venice, 'google-gemma-4-31b-it')!.outputText,
      r'$0.36',
    );
  });

  test('prices that were kept broken are left out', () async {
    SharedPreferences.setMockInitialValues({'model_prices': 'not json'});
    await ModelPrices.load();
    expect(ModelPrices.of(ApiBackend.venice, 'any'), isNull);
  });

  test("a streamed answer says what it cost, in Venice's shape and in "
      "OpenRouter's", () async {
    final answers = {
      ApiBackend.venice: {
        'usage': _usage,
        'cost': {'usd': 0.00019632, 'diem': 0},
      },
      ApiBackend.openrouter: {
        'usage': {..._usage, 'cost': 0.00019632},
      },
    };
    for (final MapEntry(key: backend, value: last) in answers.entries) {
      final chunks = await _service(
        backend,
        _stream(last),
      ).generateTextStream(_question, model: 'm').toList();
      final usage = chunks.where((c) => c.type == ChunkType.usage).single;
      expect(usage.usageInfo!.cost, 0.00019632);
      expect((await TokenHistoryService.getHistory()).last.cost, 0.00019632);

      final turn = await _service(backend, _stream(last))
          .generateToolTurnStreamWithOptions(
            _question,
            model: 'm',
            onText: (_) {},
            tools: const [],
          );
      expect(turn.cost, 0.00019632);
      expect(ToolTurn.fromJson(turn.toJson()), turn);
    }
  });

  test('without a cost in the answer there is none', () async {
    final turn = await _service(ApiBackend.openai, _stream({'usage': _usage}))
        .generateToolTurnStreamWithOptions(
          _question,
          model: 'm',
          onText: (_) {},
          tools: const [],
        );
    expect(turn.inputTokens, 1576);
    expect(turn.cost, isNull);
  });

  test("with the user's own provider key, the provider's bill is added to "
      "OpenRouter's fee", () {
    Map<String, Object?> answer(bool own) => {
      'usage': {
        'cost': 0.01,
        'is_byok': own,
        'cost_details': {'upstream_inference_cost': 0.2},
      },
    };
    expect(answerCost(answer(true)), closeTo(0.21, 1e-9));
    expect(answerCost(answer(false)), 0.01);
  });

  test('a relayed answer keeps its cost', () {
    final event = RelayChunk('r', StreamingChunk.usage(cost: 0.5));
    final read = RelayEvent.fromJson(event.toJson()) as RelayChunk;
    expect(read.chunk.usageInfo!.cost, 0.5);
  });
}
