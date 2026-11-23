import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:multi_provider_ai/src/services/backends/openaicompatible_service.dart';
import 'package:multi_provider_ai/src/services/stream_stall_guard.dart';

const _short = Duration(milliseconds: 60);

Stream<List<int>> _guard(Stream<List<int>> body) => guardStreamStalls(
  body,
  requestOptions: RequestOptions(path: '/chat/completions'),
  start: _short,
  stall: _short,
);

Matcher get _stalled => isA<DioException>().having(
  (e) => e.type,
  'type',
  DioExceptionType.receiveTimeout,
);

void main() {
  test('a body that goes quiet ends with a receive timeout', () async {
    final body = StreamController<List<int>>();
    var cancelled = false;
    body.onCancel = () => cancelled = true;
    final received = <List<int>>[];

    final future = _guard(body.stream).forEach(received.add);
    body.add([1]);

    await expectLater(future, throwsA(_stalled));
    expect(received, [
      [1],
    ]);
    expect(cancelled, isTrue, reason: 'the stalled connection is closed');
  });

  test('bytes arriving in time keep the body open', () async {
    final body = StreamController<List<int>>();
    final future = _guard(body.stream).toList();
    for (var i = 0; i < 4; i++) {
      await Future<void>.delayed(_short ~/ 2);
      body.add([i]);
    }
    await body.close();

    expect(await future, hasLength(4));
  });

  test('a paused reader is not taken for a stall', () async {
    final body = StreamController<List<int>>();
    final received = <int>[];
    final done = Completer<void>();
    late StreamSubscription<List<int>> sub;
    sub = _guard(body.stream).listen(
      (bytes) => received.addAll(bytes),
      onError: done.completeError,
      onDone: done.complete,
    );
    body.add([1]);
    await Future<void>.delayed(Duration.zero);
    sub.pause();
    await Future<void>.delayed(_short * 3);
    sub.resume();
    body.add([2]);
    await body.close();

    await done.future;
    expect(received, [1, 2]);
  });

  test('a streamed reply that stalls fails instead of waiting', () async {
    final service = OpenaiCompatibleService(apiKey: '')
      ..streamStartTimeout = _short
      ..streamStallTimeout = _short;
    final body = StreamController<Uint8List>();
    final response = Response<dynamic>(
      data: ResponseBody(body.stream, 200),
      requestOptions: RequestOptions(path: '/chat/completions'),
    );
    body.add(
      Uint8List.fromList(
        utf8.encode('data: {"choices":[{"delta":{"content":"Once"}}]}\n'),
      ),
    );

    await expectLater(
      service.parseSSEStream(response, StringBuffer()).drain<void>(),
      throwsA(_stalled),
    );
  });
}
