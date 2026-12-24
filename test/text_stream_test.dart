import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:multi_provider_ai/multi_provider_ai.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Answers each request with the next of [bodies].
class _Answers implements HttpClientAdapter {
  _Answers(this.bodies);

  final List<String> bodies;
  var _next = 0;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async => ResponseBody.fromString(
    bodies[_next],
    200,
    headers: {
      Headers.contentTypeHeader: [
        // Replicate answers with JSON before it streams.
        bodies[_next++].startsWith('{')
            ? Headers.jsonContentType
            : 'text/event-stream',
      ],
    },
  );

  @override
  void close({bool force = false}) {}
}

final _hello = MessagesContext([ChatMessage(role: 'user', content: 'Hi')]);

String _sse(List<Object> events) => [
  for (final event in events)
    'data: ${event is String ? event : jsonEncode(event)}\n\n',
].join();

Map<String, Object?> _delta(String content, [String? finish]) => {
  'choices': [
    {
      'delta': {'content': content},
      'finish_reason': finish,
    },
  ],
};

Future<List<StreamingChunk>> _chunks(Dio dio, AiService service, String body) {
  dio.httpClientAdapter = _Answers([body]);
  return service.generateTextStream(_hello, model: 'm').toList();
}

String _text(List<StreamingChunk> chunks) =>
    chunks.map((chunk) => chunk.textContent ?? '').join();

String _thinking(List<StreamingChunk> chunks) =>
    chunks.map((chunk) => chunk.thinkingContent ?? '').join();

Matcher _interrupted(String message) => throwsA(
  isA<ProviderInterruptedFailure>().having(
    (e) => e.message,
    'message',
    contains(message),
  ),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  // The token history is kept there.
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('a text stream', () {
    test('may leave out the space after data:', () async {
      final service = OpenaiCompatibleService(apiKey: '');
      final body = _sse([_delta('Once'), _delta(' upon', 'stop'), '[DONE]']);
      expect(
        _text(
          await _chunks(
            service.dio,
            service,
            body.replaceAll('data: ', 'data:'),
          ),
        ),
        'Once upon',
      );
    });

    test('fails with the provider\'s error rather than ending short', () async {
      final service = OpenRouterService(apiKey: 'k');
      await expectLater(
        _chunks(
          service.dio,
          service,
          _sse([
            _delta('Once'),
            {
              'error': {'code': 502, 'message': 'Provider returned error'},
              'choices': [
                {
                  'delta': {'content': ''},
                  'finish_reason': 'error',
                },
              ],
            },
            '[DONE]',
          ]),
        ),
        _interrupted('Provider returned error'),
      );
      await expectLater(
        _chunks(
          service.dio,
          service,
          _sse([_delta('Once'), _delta('', 'error'), '[DONE]']),
        ),
        _interrupted('ended the answer with an error'),
      );
    });

    test('looks for the thinking format afresh in each answer', () async {
      final service = OpenaiCompatibleService(apiKey: '');
      final first = await _chunks(
        service.dio,
        service,
        _sse([_delta('<think>Hmm</think>Yes', 'stop'), '[DONE]']),
      );
      expect((_thinking(first), _text(first)), ('Hmm', 'Yes'));

      final second = await _chunks(
        service.dio,
        service,
        _sse([_delta('<reasoning>Well</reasoning>No', 'stop'), '[DONE]']),
      );
      expect((_thinking(second), _text(second)), ('Well', 'No'));
    });
  });

  group('Anthropic', () {
    late AnthropicService service;

    setUp(() => service = AnthropicService(apiKey: 'k'));

    test('answers a whole request with its text blocks', () async {
      service.dio.httpClientAdapter = _Answers([
        jsonEncode({
          'content': [
            {'type': 'thinking', 'thinking': 'Hmm', 'signature': 's'},
            {'type': 'text', 'text': 'Once '},
            {'type': 'text', 'text': 'upon'},
          ],
          'stop_reason': 'end_turn',
        }),
      ]);
      expect(await service.generateText(_hello, model: 'm'), 'Once upon');
    });

    test('streams its text, counted with the whole prompt', () async {
      final chunks = await _chunks(
        service.dio,
        service,
        _sse([
          {
            'type': 'message_start',
            'message': {
              'usage': {
                'input_tokens': 5,
                'cache_read_input_tokens': 100,
                'output_tokens': 1,
              },
            },
          },
          {
            'type': 'content_block_delta',
            'index': 0,
            'delta': {'type': 'text_delta', 'text': 'Once upon'},
          },
          {
            'type': 'message_delta',
            'delta': {'stop_reason': 'end_turn'},
            'usage': {'output_tokens': 7},
          },
          {'type': 'message_stop'},
        ]),
      );
      expect(_text(chunks), 'Once upon');
      final usage = chunks.singleWhere((c) => c.usageInfo != null).usageInfo!;
      expect((usage.promptTokens, usage.completionTokens), (105, 7));
    });

    test('keeps what it streamed for the token history', () async {
      final output = StringBuffer();
      await service
          .parseSSEStream(
            Response<dynamic>(
              data: ResponseBody.fromString(
                _sse([
                  {
                    'type': 'content_block_delta',
                    'delta': {'type': 'text_delta', 'text': 'Once upon'},
                  },
                  {'type': 'message_stop'},
                ]),
                200,
              ),
              requestOptions: RequestOptions(path: '/messages'),
            ),
            output,
          )
          .drain<void>();
      expect(output.toString(), 'Once upon');
    });

    test('fails when it stops with an error event', () async {
      await expectLater(
        _chunks(
          service.dio,
          service,
          _sse([
            {
              'type': 'content_block_delta',
              'delta': {'type': 'text_delta', 'text': 'Once'},
            },
            {
              'type': 'error',
              'error': {'type': 'overloaded_error', 'message': 'Overloaded'},
            },
          ]),
        ),
        _interrupted('Overloaded'),
      );
    });
  });

  group('Gemini', () {
    Map<String, Object?> part(String text, [String? finish]) => {
      'candidates': [
        {
          'content': {
            'parts': [
              {'text': text},
            ],
          },
          'finishReason': ?finish,
        },
      ],
    };

    test('fails on an error event and on an answer cut short', () async {
      final service = GoogleService(apiKey: 'k');
      await expectLater(
        _chunks(
          service.dio,
          service,
          _sse([
            part('Once'),
            {
              'error': {'code': 503, 'message': 'The model is overloaded.'},
            },
          ]),
        ),
        _interrupted('overloaded'),
      );
      await expectLater(
        _chunks(service.dio, service, _sse([part('Once')])),
        _interrupted('before a terminal event'),
      );
      expect(
        _text(
          await _chunks(
            service.dio,
            service,
            _sse([part('Once'), part(' upon', 'STOP')]),
          ),
        ),
        'Once upon',
      );
    });
  });

  test('Replicate\'s text keeps its spaces and line breaks', () async {
    final service = ReplicateService(apiKey: 'k');
    service.dio.httpClientAdapter = _Answers([
      jsonEncode({
        'id': 'p1',
        'urls': {
          'stream': 'https://stream.example/p1',
          'get': 'https://api.example/p1',
        },
      }),
      'event: output\nid: 1\ndata: Once\n\n'
          'event: output\nid: 2\ndata:  upon\n\n'
          'event: output\nid: 3\ndata: \ndata: \ndata: A time\n\n'
          'event: done\ndata: {}\n\n',
    ]);
    final chunks = await service
        .generateTextStream(_hello, model: 'owner/m')
        .toList();
    expect(_text(chunks), 'Once upon\n\nA time');
  });
}
