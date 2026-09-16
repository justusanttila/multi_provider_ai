import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:multi_provider_ai/src/services/backends/openaicompatible_service.dart';
import 'package:multi_provider_ai/src/services/tool_failures.dart';

void main() {
  test(
    'SSE decoding preserves a UTF-8 character split across byte chunks',
    () async {
      const event =
          'data: {"choices":[{"delta":{"content":"ä"}}]}\n\ndata: [DONE]\n';
      final bytes = utf8.encode(event);
      final split = bytes.indexOf(0xc3) + 1;
      final response = Response<dynamic>(
        data: ResponseBody(
          Stream<Uint8List>.fromIterable([
            Uint8List.fromList(bytes.sublist(0, split)),
            Uint8List.fromList(bytes.sublist(split)),
          ]),
          200,
        ),
        requestOptions: RequestOptions(path: '/chat/completions'),
      );
      final service = OpenaiCompatibleService(apiKey: '');

      final chunks = await service
          .parseSSEStream(response, StringBuffer())
          .where((chunk) => chunk.textContent != null)
          .toList();

      expect(chunks.map((chunk) => chunk.textContent).join(), 'ä');
    },
  );

  test('SSE parsing rejects a non-SSE HTTP success body', () async {
    final response = Response<dynamic>(
      data: ResponseBody(
        Stream<Uint8List>.value(
          Uint8List.fromList(utf8.encode('{"choices":[]}')),
        ),
        200,
      ),
      requestOptions: RequestOptions(path: '/chat/completions'),
    );
    final service = OpenaiCompatibleService(apiKey: '');

    await expectLater(
      service.parseSSEStream(response, StringBuffer()).drain<void>(),
      throwsA(isA<MalformedProviderResponseFailure>()),
    );
  });

  test('SSE parsing rejects a prematurely closed stream', () async {
    const event = 'data: {"choices":[{"delta":{"content":"partial"}}]}\n';
    final response = Response<dynamic>(
      data: ResponseBody(
        Stream<Uint8List>.value(Uint8List.fromList(utf8.encode(event))),
        200,
      ),
      requestOptions: RequestOptions(path: '/chat/completions'),
    );
    final service = OpenaiCompatibleService(apiKey: '');

    await expectLater(
      service.parseSSEStream(response, StringBuffer()).drain<void>(),
      throwsA(isA<MalformedProviderResponseFailure>()),
    );
  });
}
