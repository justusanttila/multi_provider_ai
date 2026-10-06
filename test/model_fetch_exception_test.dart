import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:multi_provider_ai/multi_provider_ai.dart';

/// Answers every request with [status] and [body].
class _FakeAdapter implements HttpClientAdapter {
  _FakeAdapter({this.status = 200, this.body = '{}'});

  final int status;
  final String body;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    return ResponseBody.fromString(
      body,
      status,
      headers: {
        Headers.contentTypeHeader: ['application/json'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

Future<ModelFetchException> _fetchFailure(_FakeAdapter adapter) async {
  final service = OpenAIService(apiKey: 'sk-test');
  service.dio.httpClientAdapter = adapter;
  try {
    await service.fetchModels();
  } catch (error) {
    return ModelFetchException.from(error, host: 'api.openai.com');
  }
  fail('fetchModels succeeded');
}

void main() {
  test('a model list still parses', () async {
    final service = OpenAIService(apiKey: 'sk-test');
    service.dio.httpClientAdapter = _FakeAdapter(
      body: jsonEncode({
        'data': [
          {'id': 'gpt-a'},
          {'id': 'gpt-b'},
        ],
      }),
    );
    expect(await service.fetchModels(), ['gpt-a', 'gpt-b']);
  });

  test('a rejected key is an auth failure', () async {
    final failure = await _fetchFailure(_FakeAdapter(status: 401));
    expect(failure.failure, ModelFetchFailure.auth);
    expect(failure.statusCode, 401);
    expect(failure.host, 'api.openai.com');
  });

  test('a missing endpoint, a rate limit and a server error', () async {
    expect(
      (await _fetchFailure(_FakeAdapter(status: 404))).failure,
      ModelFetchFailure.endpoint,
    );
    expect(
      (await _fetchFailure(_FakeAdapter(status: 429))).failure,
      ModelFetchFailure.rateLimit,
    );
    final server = await _fetchFailure(_FakeAdapter(status: 503));
    expect(server.failure, ModelFetchFailure.server);
    expect(server.statusCode, 503);
  });

  test('an answer that is not a model list is a response failure', () async {
    final failure = await _fetchFailure(
      _FakeAdapter(body: jsonEncode({'models': 'none'})),
    );
    expect(failure.failure, ModelFetchFailure.response);
  });

  test('no connection is a network failure with a short reason', () {
    final options = RequestOptions(
      baseUrl: 'https://api.openai.com/v1',
      path: '/models',
    );
    final failure = ModelFetchException.from(
      DioException.connectionError(
        requestOptions: options,
        reason: 'lookup',
        error: const SocketException(
          "Failed host lookup: 'api.openai.com'",
          osError: OSError('No address associated with hostname', 7),
        ),
      ),
    );
    expect(failure.failure, ModelFetchFailure.network);
    expect(failure.host, 'api.openai.com');
    expect(failure.reason, 'Failed host lookup');
  });

  test('a socket failure Dio did not recognise is still a network one', () {
    final failure = ModelFetchException.from(
      DioException(
        requestOptions: RequestOptions(path: 'https://x.example/models'),
        error: const SocketException('Connection refused'),
      ),
    );
    expect(failure.failure, ModelFetchFailure.network);
    expect(failure.reason, 'Connection refused');
  });

  test('timeouts are timeouts', () {
    final options = RequestOptions(path: 'https://x.example/models');
    for (final error in [
      DioException.connectionTimeout(
        timeout: const Duration(seconds: 3),
        requestOptions: options,
      ),
      DioException.receiveTimeout(
        timeout: const Duration(seconds: 3),
        requestOptions: options,
      ),
    ]) {
      expect(
        ModelFetchException.from(error).failure,
        ModelFetchFailure.timeout,
      );
    }
  });

  test('Google without a key is an auth failure before any request', () async {
    await expectLater(
      GoogleService(apiKey: '').fetchModels(),
      throwsA(
        isA<ModelFetchException>().having(
          (e) => e.failure,
          'failure',
          ModelFetchFailure.auth,
        ),
      ),
    );
  });

  test('the factory turns any failure into a ModelFetchException', () async {
    // Nothing listens on this port, so the connection is refused at once.
    await expectLater(
      AiServiceFactory.fetchModels(
        backend: ApiBackend.openaicompatible,
        baseUrl: 'http://127.0.0.1:9/v1',
      ),
      throwsA(
        isA<ModelFetchException>()
            .having((e) => e.failure, 'failure', ModelFetchFailure.network)
            .having((e) => e.host, 'host', '127.0.0.1'),
      ),
    );
  });
}
